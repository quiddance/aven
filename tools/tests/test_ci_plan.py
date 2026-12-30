import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ci_plan as ci


class CheckPlanTests(unittest.TestCase):
    def run_plan(self, paths, event="pull_request", *, history=True, carry=()):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "output"
            summary = Path(folder) / "summary"
            env = dict(
                BASE="base", GITHUB_EVENT_NAME=event, GITHUB_OUTPUT=str(output), GITHUB_STEP_SUMMARY=str(summary)
            )
            with (
                patch("sys.stdout"),
                patch.dict(os.environ, env),
                patch.object(ci.rp, "git", return_value="head"),
                patch.object(ci, "changes", return_value=paths),
                patch.object(
                    ci, "pending_paths", return_value=("green", set(paths).union(carry)) if history else None
                ) as pending,
                patch.object(ci, "engine_summary", return_value="engine") as engine,
            ):
                ci.main(scope_only=True)
                pending.assert_not_called()
                engine.assert_not_called()
                ci.main()
                self.assertEqual(pending.call_count, int(event == "push"))
            scope, jobs = output.read_text().splitlines()
            self.assertIn(scope, ("docs_only=true", "docs_only=false"))
            self.assertEqual(
                engine.called,
                not history or event == "workflow_dispatch" or not ci.documentation_only(paths + list(carry)),
            )
            self.summary = summary.read_text()
            if not history:
                engine.assert_called_once_with(None, "head", [])
            return scope == "docs_only=true", json.loads(jobs.removeprefix("jobs="))

    def test_successor_unions_checks_before_docs_shortcut(self):
        carry = ["network/vpn/main.go"]
        for paths in (["docs/FAQ.md"], ["changes/next.md"], ["tools/other.py"]):
            _, jobs = self.run_plan(paths, "push", carry=carry)
            self.assertEqual(jobs, ci.classify(paths + carry))
        self.assertTrue(all(self.run_plan(["changes/next.md"], "push", carry=[".github/workflows/ci.yml"])[1].values()))

    def test_missing_main_history_forces_all_jobs_even_for_docs(self):
        self.assertTrue(all(self.run_plan(["docs/FAQ.md"], "push", history=False)[1].values()))
        with patch.object(ci.rp, "git", return_value="head\nbase\ngreen"):
            for failure in [subprocess.TimeoutExpired("gh", 30), ValueError("malformed")]:
                with patch.object(ci, "actions", side_effect=failure):
                    self.assertIsNone(ci.pending_paths("base", "head"))
            with patch.object(ci, "actions", return_value={"workflow_runs": []}) as query:
                self.assertIsNone(ci.pending_paths("unrelated", "head"))
                query.assert_not_called()
                self.assertIsNone(ci.pending_paths("base", "head"))

    def test_summary_counts_only_effective_additions(self):
        self.run_plan(["core/README.md"], "push", carry=["core/Sources/App.swift"])
        self.assertIn("Additional checks — core, mac.", self.summary)
        self.run_plan(["docs/FAQ.md"], "push", carry=["core/README.md"])
        self.assertIn("Additional checks — none.", self.summary)

    def test_unknown_baseline_and_reverted_pin_still_validate_tip(self):
        pin = dict(version="158.0.8000.1", commit="expected")
        with (
            patch.object(ci.rp, "lock_at", return_value=pin),
            patch("chromium_roll.resolve", return_value="wrong") as resolve,
        ):
            for base, paths in [(None, []), ("green", [ci.rp.MAC.lock])]:
                with self.assertRaisesRegex(ValueError, "Chromium tag"):
                    ci.engine_summary(base, "head", paths)
                resolve.assert_called_once_with(pin["version"])
                resolve.reset_mock()

    def test_cancelled_main_pushes_keep_reverted_renamed_and_deleted_inputs(self):
        with tempfile.TemporaryDirectory() as folder:

            def git(*args):
                return subprocess.check_output(["git", "-C", folder, *args], text=True).strip()

            def commit():
                git("add", ".")
                git(
                    "-c",
                    "user.name=CI",
                    "-c",
                    "user.email=ci@example.invalid",
                    "-c",
                    "commit.gpgsign=false",
                    "commit",
                    "-qm",
                    "fixture",
                )
                return git("rev-parse", "HEAD")

            git("init", "-q")
            root = Path(folder)
            for name in ("core", "network/vpn", "docs"):
                (root / name).mkdir(parents=True)
            original = root / "core/file.swift"
            original.write_text("initial")
            anchor = commit()
            original.rename(root / "docs/moved.md")
            vpn = root / "network/vpn/new.go"
            vpn.touch()
            cancelled = commit()
            vpn.unlink()
            base = commit()
            (root / "docs/info.md").touch()
            head = commit()
            good = dict(head_sha=anchor, event="push", head_branch="main", conclusion="success")
            runs = [
                dict(good, head_sha=base, event="pull_request"),
                dict(good, head_sha=base, head_branch="other"),
                dict(good, head_sha=cancelled, conclusion="cancelled"),
                dict(good, head_sha=head),
                good,
            ]
            check_output = subprocess.check_output
            with (
                patch.dict(os.environ, GITHUB_REPOSITORY=ci.rp.REPO),
                patch.object(ci, "actions", return_value={"workflow_runs": runs}),
                patch.object(
                    subprocess, "check_output", side_effect=lambda *a, **kw: check_output(*a, cwd=folder, **kw)
                ),
            ):
                start, paths = ci.pending_paths(base, head)
                self.assertEqual(start, anchor)
                self.assertEqual(paths, {"core/file.swift", "docs/moved.md", "network/vpn/new.go", "docs/info.md"})
                self.assertTrue(ci.classify(paths)["vpn"])
                self.assertTrue(ci.classify(paths)["core"])
                runs.append(dict(good, head_sha=base))
                self.assertEqual(ci.pending_paths(base, head), (base, {"docs/info.md"}))

    def test_documentation_skips_engine_builds_tests_and_release_preview(self):
        paths = [
            "README.md",
            "CONTRIBUTING.md",
            "CODE_OF_CONDUCT.md",
            "SECURITY.md",
            "docs/guide/FAQ.md",
            "assets/readme/aven-window.webp",
            "platforms/macos/README.md",
            "tools/fixtures/README.md",
            ".github/pull_request_template.md",
        ]
        for event in ("pull_request", "push"):
            docs_only, jobs = self.run_plan(paths, event)
            self.assertTrue(docs_only)
            self.assertEqual(jobs, dict.fromkeys(ci.classify([]), False))
        docs_only, jobs = self.run_plan(paths, "workflow_dispatch")
        self.assertFalse(docs_only)
        self.assertTrue(all(jobs.values()))

    def test_mixed_and_release_changes_keep_checks(self):
        for path in [
            "changes/topic.md",
            "releases/macos/notes.md",
            "releases/launch/macos.md",
            "network/vpn/README.md",
            "platforms/windows/vault/DOKANY_MODIFICATIONS.md",
            "docs/script.py",
            ".github/workflows/ci.yml",
            "tools/engine.py",
            "core/Sources/Model.swift",
        ]:
            with self.subTest(path=path):
                docs_only, jobs = self.run_plan(["docs/FAQ.md", path])
                self.assertFalse(docs_only)
                self.assertEqual(jobs, ci.classify([path]))
        self.assertFalse(self.run_plan([])[0])

    def test_scope(self):
        self.assertFalse(any(ci.classify(["docs/FAQ.md", "changes/topic.md"]).values()))
        for path, names in [
            ("platforms/macos/Sources/AvenUI/UI.swift", {"mac"}),
            ("platforms/macos/Tests/PrivateSpaceJournal.c", {"mac"}),
            ("tools/macos_private_space.py", {"mac", "tooling"}),
            ("updater/main.go", {"updater", "mac"}),
            ("network/vpn/main.go", {"vpn", "mac"}),
            ("Package.swift", {"core", "mac", "folio"}),
            ("tools/folio-eidos/pins.json", {"mac", "folio", "tooling"}),
            ("tools/folio_build.py", {"folio", "tooling"}),
            ("core/Sources/AvenCore/FolioFiles.swift", {"core", "mac", "folio"}),
            ("core/folio-files/bridge.rs", {"core", "mac", "folio"}),
            ("core/Sources/AvenCore/LocalFolios.swift", {"core", "mac", "folio"}),
            ("platforms/macos/Sources/AvenUI/FolioPane.swift", {"mac", "folio"}),
            ("platforms/macos/Sources/AvenKit/AvenStore.swift", {"mac", "folio"}),
            ("platforms/macos/Sources/AvenUI/AvenWindow.swift", {"mac", "folio"}),
            ("platforms/macos/Sources/AvenUI/EngineSmoke.swift", {"mac", "folio"}),
            ("chromium/adblock/src/lib.rs", {"native", "mac", "adblock"}),
            ("platforms/macos/chromium/lock.json", {"native", "mac"}),
            ("tools/engine.py", {"native", "mac", "tooling", "folio"}),
            ("tools/platform_codecs.py", {"native", "mac", "tooling"}),
            ("platforms/windows/args.gn", {"native"}),
            ("platforms/desktop/chromium/pdf_viewer.patch", {"native", "mac"}),
            ("platforms/desktop/chromium/pdf_commands.h", {"native", "mac"}),
            ("platforms/windows/chromium/platform_codecs.patch", {"native"}),
            ("platforms/windows/Tests/pdf_viewer_test.cc", {"native"}),
            ("platforms/windows/Tests/pdf_viewer_test.py", {"native"}),
            ("platforms/windows/Tests/zoom_shortcuts_test.py", {"native"}),
            ("platforms/windows/WinUI/PdfToolbar.h", {"native"}),
            ("platforms/windows/chromium/pdf_native.h", {"native"}),
            ("platforms/windows/chromium/aven_pdf.h", {"native"}),
            ("platforms/windows/chromium/pdf_bridge.h", {"native"}),
            ("platforms/desktop/build.py", {"native"}),
            ("tools/fixtures/media-probe.mjs", {"native", "tooling"}),
            ("tools/fixtures/protected-media.html", {"native", "tooling"}),
            ("tools/fixtures/native-audio.aac", {"native", "tooling"}),
            ("tools/fixtures/native-media.mp4", {"native", "tooling"}),
            ("tools/media_probe.py", {"native", "tooling"}),
            ("tools/tests/media_probe.test.mjs", {"native", "tooling"}),
            ("tools/tests/test_media_probe.py", {"native", "tooling"}),
            ("tools/tests/test_platform_media.py", {"native", "tooling"}),
        ]:
            self.assertEqual({k for k, v in ci.classify([path]).items() if v}, names)
        for root in ci.rp.MAC.native:
            self.assertTrue(ci.classify([root])["native"])
        self.assertTrue(all(ci.classify([".github/workflows/ci.yml"]).values()))

    def test_engine_routes(self):
        old = dict(version="158.0.8000.1", depot_tools_commit="one")
        self.assertEqual(ci.engine_route(old, old, False), "reuse cached engine")
        self.assertEqual(ci.engine_route(old, old, True), "incremental native build")
        self.assertEqual(ci.engine_route(old, dict(old, version="158.0.8000.2"), True), "incremental Chromium patch")
        for new in [dict(old, version="159.0.8001.1"), dict(old, depot_tools_commit="two")]:
            self.assertEqual(ci.engine_route(old, new, True), "cold build review")

    def test_renamed_and_deleted_paths(self):
        with patch.object(subprocess, "check_output", return_value=b"docs/a\nfile\0tools/engine.py\0") as diff:
            paths = ci.changes("base", "head")
            self.assertIn("--no-renames", diff.call_args.args[0])
            self.assertTrue(ci.classify(paths)["native"])
            self.assertEqual(paths[0], "docs/a\nfile")

    def test_xctest_reports_never_accept_incomplete_or_mismatched_runs(self):
        from ci_swift import report, require_success

        failure = [
            "Test Case '-[AvenKitTests.Example testOne]' failed (0.01 seconds).",
            "Test Suite 'All tests' failed at 2026-12-19.",
            "Executed 1 test, with 1 failure (0 unexpected) in 0.01 seconds",
        ]
        data = report(failure, 1)
        self.assertEqual(data["failed"], ["AvenKitTests.Example testOne"])
        self.assertRaises(SystemExit, require_success, data)
        success = [
            "Test Case '-[AvenKitTests.Example testOne]' passed (0.01 seconds).",
            "Test Suite 'All tests' passed at 2026-12-19.",
            "Executed 1 test, with 0 failures (0 unexpected) in 0.01 seconds",
        ]
        require_success(report(success, 0))
        self.assertRaises(ValueError, report, success, 1)
        self.assertRaises(SystemExit, require_success, dict(report(success, 0), unexpected=1))
        self.assertRaises(ValueError, report, failure, 0)
        self.assertRaises(ValueError, report, failure[:-1], 1)
        self.assertRaises(ValueError, report, failure[1:], 1)
        self.assertRaises(ValueError, report, [], 0)
        self.assertRaises(ValueError, report, failure, -9)
