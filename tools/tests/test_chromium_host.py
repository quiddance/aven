import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import chromium_host as host
import chromium_metadata as metadata
import engine

PIN = engine.read_lock(engine.ROOT / host.PIN)
NEXT = dict(PIN, commit="b" * 40, version="999.0.1.9")


def git(root, *args):
    return subprocess.check_output(["git", "-C", root, *args], text=True).strip()


def commit(root):
    git(root, "init", "-q")
    git(root, "add", ".")
    git(
        root,
        "-c",
        "user.name=test",
        "-c",
        "user.email=test@example.invalid",
        "commit",
        "-qm",
        "fixture",
        "--allow-empty",
    )
    return git(root, "rev-parse", "HEAD")


class HostTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve() / "aven"
        self.tree = self.root.parent / "linked"
        path = self.root / host.PIN
        path.parent.mkdir(parents=True)
        path.write_text(json.dumps(PIN))
        git_ref = commit(self.root)
        git(self.root, "update-ref", host.MAIN, git_ref)
        git(self.root, "worktree", "add", "--quiet", "--detach", self.tree)
        self.local = self.root / ".local"
        self.slot = self.local / "engines" / PIN["commit"]

    def advance(self):
        (self.root / host.PIN).write_text(json.dumps(NEXT))
        git(self.root, "update-ref", host.MAIN, commit(self.root))

    def test_defaults_follow_fetch_without_touching_tracked_or_dirty_files(self):
        local = self.tree / host.PIN
        dirty = json.dumps(dict(PIN, version="158.0.1.4"))
        local.write_text(dirty)
        git(self.tree, "add", host.PIN)
        local.write_text("unfinished change")
        before = git(self.tree, "diff", "HEAD")
        with (
            patch.object(engine, "ROOT", self.tree),
            patch.object(engine, "LOCAL", self.tree / ".local"),
            patch.object(engine, "sync") as sync,
            patch.object(sys, "argv", ["engine.py", "sync"]),
        ):
            engine.main()
            sync.assert_called_once_with(PIN)
            self.advance()
            engine.main()
            sync.assert_called_with(NEXT)
            self.assertEqual(git(self.tree, "diff", "HEAD"), before)
            self.assertEqual(git(self.tree, "show", f":{host.PIN}"), dirty)
            self.assertEqual(local.read_text(), "unfinished change")

    def test_explicit_lock_and_source_kit_do_not_follow_local_defaults(self):
        candidate = self.tree / "candidate.json"
        candidate.write_text(json.dumps(NEXT))
        with (
            patch.object(engine, "ROOT", self.tree),
            patch.object(engine, "LOCAL", self.tree / ".local"),
            patch.object(engine, "build") as build,
            patch.object(sys, "argv", ["engine.py", "build", "--lock", str(candidate)]),
        ):
            engine.main()
            build.assert_called_once_with(NEXT)
        kit = self.root.parent / "kit"
        (kit / host.PIN).parent.mkdir(parents=True)
        (kit / host.PIN).write_text(json.dumps(NEXT))
        with patch.object(engine, "ROOT", kit):
            self.assertEqual(engine.default_lock(), NEXT)

    def test_default_accept_preserves_local_edits_and_rejects_mid_verification_change(self):
        local = self.tree / host.PIN
        local.write_text("uncommitted")
        work = self.tree / ".local/engines" / PIN["commit"]
        work.mkdir(parents=True)
        receipt = work / "verification.json"
        receipt.write_text(json.dumps({"lock": PIN}))
        with (
            patch.object(engine, "ROOT", self.tree),
            patch.object(engine, "LOCAL", self.tree / ".local"),
            patch.object(engine, "inputs", return_value="inputs"),
            patch.object(engine, "validate_receipt") as validate,
            patch.object(sys, "argv", ["engine.py", "accept"]),
        ):
            engine.main()
            self.assertEqual(local.read_text(), "uncommitted")
            accepted = self.tree / ".local/accepted.json"
            self.assertEqual(json.loads(accepted.read_text())["lock"], PIN)
            validate.side_effect = lambda *args: self.advance()
            with self.assertRaisesRegex(ValueError, "pin changed"):
                engine.main()
            self.assertFalse((self.tree / ".local/previous-accepted.json").exists())

    def test_missing_main_or_ref_move_fails_closed(self):
        with self.assertRaisesRegex(ValueError, "pin changed"), host.operation(self.tree, PIN, explicit=False):
            self.advance()
        git(self.root, "update-ref", "-d", host.MAIN)
        with self.assertRaisesRegex(ValueError, "fetch origin main"):
            host.active(self.tree)

    def test_duplicate_cli_sync_stops_before_download(self):
        self.slot.mkdir(parents=True)
        with (
            patch.object(engine, "ROOT", self.tree),
            patch.object(engine, "LOCAL", self.tree / ".local"),
            patch.object(engine, "sync") as sync,
            patch.object(sys, "argv", ["engine.py", "sync"]),
        ):
            with self.assertRaisesRegex(ValueError, "already exists"):
                engine.main()
            sync.assert_not_called()
        self.assertFalse((self.tree / ".local/engines").exists())

    def test_redirected_cli_lock_cannot_truncate_a_receipt(self):
        self.local.mkdir()
        receipt = self.local / "accepted.json"
        receipt.write_text("protected")
        guard = self.local / "engine-operation.lock"
        with (
            patch.object(engine, "ROOT", self.root),
            patch.object(engine, "LOCAL", self.local),
            patch.object(engine, "sync") as sync,
            patch.object(sys, "argv", ["engine.py", "sync"]),
        ):
            guard.symlink_to(receipt)
            with self.assertRaises(OSError):
                engine.main()
            guard.unlink()
            os.link(receipt, guard)
            with self.assertRaisesRegex(ValueError, "Unsafe engine operation lock"):
                engine.main()
            sync.assert_not_called()
            self.assertEqual(receipt.read_text(), "protected")

    def test_interrupted_controller_blocks_next_producer(self):
        script = (
            "import os,sys,pathlib,chromium_host as host,engine\n"
            "root=pathlib.Path(sys.argv[1])\n"
            "with host.operation(root,engine.read_lock(root / host.PIN),explicit=False): os._exit(7)"
        )
        result = subprocess.run([sys.executable, "-c", script, self.root], cwd=engine.ROOT / "tools", check=False)
        self.assertEqual(result.returncode, 7)
        pending = self.local / "build-sessions" / host.PENDING
        self.assertEqual(json.loads(pending.read_text())["target"], str(self.slot))
        with self.assertRaisesRegex(ValueError, "producer retirement"), host.operation(self.tree, PIN, explicit=False):
            self.fail()
        self.assertTrue(pending.exists())

    def test_lease_spans_worktrees_and_releases_after_failure(self):
        with self.assertRaisesRegex(ValueError, "owns the build slot"):
            with host.operation(self.root, PIN, explicit=False), host.operation(self.tree, PIN, explicit=False):
                self.fail()
        with host.operation(self.tree, PIN, explicit=False):
            pass

    def test_reviewed_pin_and_single_candidate(self):
        self.slot.mkdir(parents=True)
        changed = dict(PIN, commit="c" * 40)
        for lock, explicit in ((NEXT, False), (changed, True), (dict(NEXT, version="1.0.0.0"), True)):
            with (
                self.assertRaisesRegex(ValueError, "Expected Chromium"),
                host.operation(self.tree, lock, explicit=explicit),
            ):
                self.fail()
        with host.operation(self.tree, NEXT, explicit=True):
            (self.tree / ".local/engines" / NEXT["commit"]).mkdir(parents=True)
        other = dict(NEXT, commit="e" * 40, version="999.0.1.10")
        with self.assertRaisesRegex(ValueError, "staging slot"), host.operation(self.root, other, explicit=True):
            self.fail()
        with host.operation(self.root, PIN, explicit=False):
            pass

    def test_retired_receipts_and_existing_rollback_are_preserved(self):
        old = self.local / "engines" / ("d" * 40)
        (old / "src/out").mkdir(parents=True)
        (old / "prepared.json").touch()
        self.assertIsNone(host.revision(old))
        previous = self.local / "engines/old"
        (previous / "src").mkdir(parents=True)
        head = commit(previous / "src")
        previous = previous.rename(previous.with_name(head))
        receipt = self.local / "previous-accepted.json"
        receipt.write_text(json.dumps({"lock": dict(PIN, commit=head, version="1.0.0.0")}))
        with host.operation(self.root, NEXT, explicit=True):
            pass
        self.assertTrue(previous.exists())
        self.assertTrue(receipt.exists())
        receipt.write_text(json.dumps({"lock": dict(NEXT, commit=head)}))
        with self.assertRaisesRegex(ValueError, "staging slot"), host.operation(self.root, NEXT, explicit=True):
            self.fail()

    def test_report_checks_real_head_and_skips_linked_receipt(self):
        (self.slot / "src").mkdir(parents=True)
        head = commit(self.slot / "src")
        (self.local / "accepted.json").symlink_to(self.root / host.PIN)
        (self.slot.parent / "redirected").symlink_to(self.tree)
        output = io.StringIO()
        with redirect_stdout(output):
            host.report(self.tree, measure=True)
        self.assertIn("other HEAD " + head, output.getvalue())
        self.assertIn("Unverified receipt", output.getvalue())
        self.assertIn("Skipped", output.getvalue())
        self.assertIn("GiB", output.getvalue())
        with self.assertRaisesRegex(ValueError, "Unexpected Chromium"), host.operation(self.root, PIN, explicit=False):
            self.fail()

    def test_incomplete_git_database_never_inherits_parent_head(self):
        (self.slot / "src/.git").mkdir(parents=True)
        with self.assertRaises(subprocess.CalledProcessError):
            host.revision(self.slot)

    def test_refuses_linked_engine_root(self):
        self.local.mkdir()
        (self.local / "engines").symlink_to(self.tree)
        with self.assertRaisesRegex(ValueError, "Unsafe directory"), host.operation(self.root, PIN, explicit=False):
            self.fail()

    def test_live_comparison_uses_published_stable_and_reports_migration(self):
        releases = [dict(tag_name=tag, draft=False, prerelease=False) for tag in ("nightly/v9.1.2", "macos/v1.0.1")]
        output = io.StringIO()
        with (
            patch("release_flow.pages", return_value=releases),
            patch.object(host, "published", return_value=PIN) as fetch,
            patch.object(metadata, "stable_rollouts", return_value={NEXT["version"]: 1}),
            patch.object(metadata, "release_commit", return_value=NEXT["commit"]),
            redirect_stdout(output),
        ):
            host.check(self.root)
            (self.root / host.PIN).write_text(json.dumps(NEXT))
            host.check(self.root)
            self.assertIn("local builds follow the reviewed pin", output.getvalue())
        self.assertEqual([call.args[0] for call in fetch.call_args_list[:2]], ["main", "macos/v1.0.1"])
        self.assertIn("review migration", output.getvalue())


class RolloutTests(unittest.TestCase):
    def test_limited_control_and_expired_cohorts_do_not_displace_stable(self):
        def row(patch_number, fraction, **kwargs):
            return dict(version=f"159.0.1.{patch_number}", fraction=fraction, serving={}, **kwargs)

        expired = row(15, 1)
        expired["serving"]["endTime"] = "2026-01-01"
        releases = [
            row(9, 1),
            row(10, 0.5),
            row(10, 0.01),
            row(11, 0.005),
            row(12, 1, rolloutData=[{"tag": ["control"]}]),
            expired,
        ]
        with patch.object(metadata, "_read", return_value=json.dumps({"releases": releases})):
            self.assertEqual(metadata.latest_mac_version(), "159.0.1.10")
            self.assertEqual(metadata.stable_rollouts()["159.0.1.11"], 0.005)

    def test_incomplete_or_ambiguous_rollout_fails_closed(self):
        for response in ({"nextPageToken": "more"}, {"releases": []}, {"releases": [dict(version="bad", fraction=1)]}):
            with patch.object(metadata, "_read", return_value=json.dumps(response)), self.assertRaises(ValueError):
                metadata.latest_mac_version()
