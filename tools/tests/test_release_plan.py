import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import chromium_metadata
import chromium_roll
import release_flow as flow
import release_plan as rp

LOCK = json.loads((Path(__file__).resolve().parents[2] / rp.MAC.lock).read_bytes())


class ReleaseInputs(unittest.TestCase):
    def test_numeric_target_release_only(self):
        entries = [
            dict(tag_name=t, draft=False, prerelease=False) for t in ("windows/v3.0.0", "macos/v1.10.0", "macos/v1.9.1")
        ]
        entries.append(dict(tag_name="macos/v2.0.0", draft=True, prerelease=False))
        entries.append(dict(tag_name="macos/v2.1.0", draft=False, prerelease=True))
        self.assertEqual(rp.previous_tag(entries), "macos/v1.10.0")
        self.assertEqual(rp.next_version("1.10.0", ["feature"]), "1.11.0")
        self.assertEqual(rp.next_version("1.10.0", ["security"]), "1.10.1")
        self.assertEqual(rp.next_version("1.10.0", [], "major"), "2.0.0")
        for bad in ("v1.2.3", "1.2", "01.2.3", "1.2.4294967296", "1.2.3-alpha"):
            with self.assertRaises(ValueError):
                rp.numeric(bad)

        entries.extend(
            dict(tag_name=t, draft=False, prerelease=False) for t in ("stable/v1.11.0", "nightly/v2026.12.30")
        )
        self.assertEqual(rp.previous_tag(entries), "stable/v1.11.0")

    def test_notes(self):
        text = "# Aven\n\nHello.\n\n## Fixes\n- [More](https://aven.space)\n"
        rp.validate_notes(text)
        for extra in (
            "<img src=x>",
            "![alt](https://aven.space)",
            "[More](http://aven.space)",
            "x | y",
            "[x](javascript:alert(1))",
            "é" * 8192,
            "```",
        ):
            with self.assertRaises(ValueError):
                rp.validate_notes(text + extra + "\n")

    def test_fragments(self):
        self.assertEqual(
            rp.fragment("changes/note.md", "macos,linux fix\nFixed the sidebar.")["targets"], ["macos", "linux"]
        )
        for text in ("mac fix\nHello", "macos unknown\nHello", "all fix\n", "macos feature\n<script>"):
            with self.assertRaises(ValueError):
                rp.fragment("changes/note.md", text)

    def test_chromium_version_and_tag_metadata(self):
        version = "158.0.8127.107"
        commit = "b" * 40
        with patch.object(chromium_metadata.subprocess, "check_output") as download:
            download.side_effect = [
                json.dumps({"versions": [{"version": version}]}).encode() + b"\n200",
                b")]}'\n" + json.dumps({"commit": commit}).encode() + b"\n200",
                b"\n302",
            ]
            self.assertEqual(chromium_metadata.latest_mac_version(), version)
            self.assertEqual(
                download.call_args.args[0][-1],
                "https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/stable/versions?pageSize=1",
            )
            self.assertEqual(chromium_roll.resolve(version), commit)
            command = download.call_args.args[0]
            self.assertEqual(
                command[-1], f"https://chromium.googlesource.com/chromium/src/+/refs/tags/{version}?format=JSON"
            )
            self.assertEqual(command[command.index("--max-time") + 1], "30")
            with self.assertRaisesRegex(ValueError, "Expected HTTP 200"):
                chromium_metadata.latest_mac_version()

    def test_chromium_tags_and_branch(self):
        lock = dict(LOCK, version="158.0.8127.18", commit="a" * 40)
        with patch.object(chromium_roll, "resolve", side_effect=["b" * 40, "a" * 40]):
            files = chromium_roll.proposal(lock, "158.0.8127.107", "b" * 40)
            self.assertEqual(json.loads(files[rp.MAC.lock])["commit"], "b" * 40)
        for version in ("159.0.8154.113", "158.0.8128.1", "158.0.8127.18"):
            with self.assertRaises(ValueError):
                chromium_roll.proposal(lock, version, "c" * 40)
        with patch.object(chromium_roll, "resolve", return_value="e" * 40), self.assertRaises(ValueError):
            chromium_roll.proposal(lock, "158.0.8127.107", "b" * 40)

    def test_changelog_credits_and_direct_commits(self):
        pr = dict(number=45, user=dict(login="someone"), title="Tab search")
        with (
            patch.object(flow, "git", side_effect=["first\nsecond\nthird", "Documentation"]),
            patch.object(flow, "merged", side_effect={"first": [pr], "second": [pr], "third": []}.__getitem__),
        ):
            lines = flow.history(dict(previous="macos/v1.0.0", previous_commit="old", base="new"), preview=True)
        self.assertEqual(len(lines), 2)
        self.assertIn("/pull/45", lines[0])
        self.assertIn("someone", lines[0])
        self.assertIn("direct commit", lines[1])

    def test_preview_and_proposal_read_the_same_associations_in_order(self):
        commits = [str(i) for i in range(11)]
        with patch.object(flow, "merged", side_effect=lambda sha: [sha]):
            for preview in (True, False):
                self.assertEqual(list(flow.associations(commits, preview=preview)), [[sha] for sha in commits])

    def test_failed_lookup_cannot_produce_partial_release_credits(self):
        def lookup(sha):
            if sha == "second":
                raise ValueError("incomplete history")
            return []

        with (
            patch.object(flow, "git", return_value="first\nsecond"),
            patch.object(flow, "merged", side_effect=lookup),
            self.assertRaisesRegex(ValueError, "incomplete history"),
        ):
            flow.history(dict(previous="macos/v1.0.0", previous_commit="old", base="new"), preview=True)


class ReleaseHistory(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        previous = os.getcwd()
        os.chdir(tmp.name)
        self.addCleanup(os.chdir, previous)
        rp.git("init", "-q", "-b", "main")
        rp.git("config", "user.name", "Release test")
        rp.git("config", "user.email", "test@example.invalid")
        rp.git("config", "commit.gpgSign", "false")
        self.put("releases/launch/macos.md", "# Welcome to Aven\n\nStart here.\n\n## Tabs\n- Pin a tab.\n")
        self.put(rp.MAC.lock, json.dumps(LOCK))
        self.initial = self.commit()
        rp.git("tag", "macos/v1.0.0")

    def put(self, path, value):
        p = Path(path)
        p.parent.mkdir(exist_ok=True, parents=True)
        p.write_text(value)

    def commit(self):
        rp.git("add", ".")
        rp.git("commit", "-qm", "Test")
        return rp.git("rev-parse", "HEAD")

    def test_first_launch(self):
        plan, notes = rp.release_plan(self.initial, None)
        self.assertEqual(plan["tag"], "stable/v1.0.0")
        self.assertTrue(plan["native_changed"])
        self.assertIn("Welcome to Aven", notes)

    def test_channel_predecessor(self):
        rp.git("tag", "stable/v1.0.1")
        self.put("changes/search.md", "all fix\nSearch your tabs.")
        base = self.commit()
        plan, _ = rp.release_plan(base, "stable/v1.0.1")
        self.assertEqual(plan["tag"], "stable/v1.0.2")
        for tag in ("nightly/v2026.12.30", "stable/v1.0.1/v2.0.0"):
            with self.assertRaises(ValueError):
                rp.release_plan(base, tag)

    def test_publish_only_target_fragments(self):
        self.put("changes/windows.md", "windows feature\nWindows only.")
        self.put("changes/ci.md", "all internal\nHidden detail.")
        self.assertIsNone(rp.release_plan(self.commit(), "macos/v1.0.0"))
        self.put("changes/search.md", "all feature\nSearch your tabs.")
        self.put("changes/security.md", "macos security\nSecurity fixes.")
        base = self.commit()
        plan, notes = rp.release_plan(base, "macos/v1.0.0")
        self.assertEqual((plan["version"], plan["priority"]), ("1.1.0", "urgent"))
        self.assertFalse(plan["native_changed"])
        self.assertNotIn("Windows only", notes)
        self.assertNotIn("Hidden", notes)
        flow.write_files(Path(rp.MAC.folder), rp.outputs(plan, notes, ["- Test entry"]))
        self.put("releases/macos/notes.md", notes.replace("your tabs", "open tabs"))
        head = self.commit()
        artifact = rp.freeze(base, head, "macos/v1.0.0")
        self.assertIn("open tabs", artifact["changelog.md"])
        self.assertEqual(json.loads(artifact["website.json"])["notes"], artifact["notes.md"])
        self.assertEqual(json.loads(artifact["candidate.json"])["commit"], head)
        self.assertIn("macos/v1.0.0...stable/v1.1.0", artifact["changelog.md"])
        with self.assertRaises(ValueError):
            rp.freeze(self.initial, head, "macos/v1.0.0")

    def test_sdk_pin_changes_native_inputs(self):
        self.put("changes/cosmetic.md", "macos,windows feature\nHide matching ad slots.")
        before, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.assertFalse(before["native_changed"])
        for name in ("Cargo.lock", "Cargo.toml", "sdk.py"):
            with self.subTest(name=name):
                self.put("chromium/adblock/" + name, "changed")
                after, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
                self.assertTrue(after["native_changed"])
                self.assertNotEqual(before["native_inputs_sha256"], after["native_inputs_sha256"])
                before = after

    def test_debugging_consent_changes_native_inputs(self):
        self.put("changes/consent.md", "macos,windows fix\nExpire consent.")
        before, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.put("platforms/desktop/chromium/debugging_consent.h", "changed")
        after, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.assertFalse(before["native_changed"])
        self.assertTrue(after["native_changed"])
        self.assertNotEqual(before["native_inputs_sha256"], after["native_inputs_sha256"])

    def test_prompt_text_header_changes_native_inputs(self):
        self.put("changes/prompt.md", "macos fix\nPreserve prompt text.")
        before, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.put("platforms/desktop/chromium/web_prompt_text.h", "changed")
        after, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.assertFalse(before["native_changed"])
        self.assertTrue(after["native_changed"])
        self.assertNotEqual(before["native_inputs_sha256"], after["native_inputs_sha256"])

    def test_page_screenshot_header_changes_native_inputs(self):
        self.put("changes/capture.md", "macos fix\nKeep the selected capture inside its pane.")
        before, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.put("platforms/desktop/chromium/page_screenshot.h", "changed")
        after, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.assertFalse(before["native_changed"])
        self.assertTrue(after["native_changed"])
        self.assertNotEqual(before["native_inputs_sha256"], after["native_inputs_sha256"])

    def test_full_page_capture_changes_native_inputs(self):
        self.put("changes/capture.md", "macos feature\nCapture a full page.")
        before, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.put("platforms/desktop/chromium/full_page_capture.inc", "changed")
        after, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.assertFalse(before["native_changed"])
        self.assertTrue(after["native_changed"])
        self.assertNotEqual(before["native_inputs_sha256"], after["native_inputs_sha256"])

    def test_site_script_changes_native_inputs(self):
        self.put("changes/site-script.md", "macos feature\nEnable a local site script.")
        before, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.put("platforms/desktop/chromium/site_script.h", "changed")
        after, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.assertFalse(before["native_changed"])
        self.assertTrue(after["native_changed"])
        self.assertNotEqual(before["native_inputs_sha256"], after["native_inputs_sha256"])

    def test_stale_or_modified_release(self):
        self.put("changes/a.md", "macos chromium\nRefresh Chromium.")
        self.put("platforms/macos/chromium/args.gn", "changed")
        base = self.commit()
        plan, notes = rp.release_plan(base, "macos/v1.0.0")
        self.assertTrue(plan["native_changed"])
        plan["tag"] = "macos/v9.9.9"
        flow.write_files(Path(rp.MAC.folder), rp.outputs(plan, notes, []))
        with self.assertRaises(ValueError):
            rp.freeze(base, self.commit(), "macos/v1.0.0")

    def test_shared_codec_patches_are_native_inputs(self):
        self.put("changes/media.md", "macos chromium\nUpdate playback.")
        before, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
        self.assertFalse(before["native_changed"])
        for name in (
            "platforms/desktop/chromium/ffmpeg-adts.patch",
            "platforms/desktop/chromium/pdf_viewer.patch",
            "platforms/desktop/chromium/pdf_commands.h",
            "platforms/desktop/chromium/platform_codecs.patch",
            "tools/platform_codecs.py",
        ):
            with self.subTest(name=name):
                self.put(name, "changed")
                after, _ = rp.release_plan(self.commit(), "macos/v1.0.0")
                self.assertTrue(after["native_changed"])
                self.assertNotEqual(before["native_inputs_sha256"], after["native_inputs_sha256"])
                before = after

    def test_branch_fallback_and_preserving_edits(self):
        remote = Path(self._temp_dir()) / "remote.git"
        rp.git("init", "-q", "--bare", str(remote))
        rp.git("remote", "add", "origin", str(remote))
        rp.git("push", "-q", "origin", "main")
        denied = subprocess.CalledProcessError(
            1, ["gh"], output="GitHub Actions is not permitted to create or approve pull requests"
        )
        with (
            patch.object(flow, "require_main"),
            patch.object(flow, "api", side_effect=[[], denied]),
            patch.object(flow, "summary") as output,
        ):
            flow.update_branch(flow.BRANCH, "test", {"releases/macos/notes.md": "Generated."}, "Body")
            self.assertIn("comparison link", output.call_args.args[0])
        branch = "origin/" + flow.BRANCH
        rp.git("switch", "-q", "--detach", branch)
        self.put("releases/macos/notes.md", "Hand edit.")
        manual = self.commit()
        rp.git("push", "-q", "origin", "HEAD:refs/heads/" + flow.BRANCH)
        rp.git("switch", "-q", "main")
        with patch.object(flow, "require_main"), self.assertRaisesRegex(ValueError, "manual edits"):
            flow.update_branch(flow.BRANCH, "test", {"releases/macos/notes.md": "Replacement."}, "Body")
        self.assertEqual(rp.git("rev-parse", branch), manual)

    def _temp_dir(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        return tmp.name
