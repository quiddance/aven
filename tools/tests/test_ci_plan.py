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
    def run_plan(self, paths, event="pull_request"):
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
                patch.object(ci, "engine_summary", return_value="engine") as engine,
            ):
                ci.main(scope_only=True)
                engine.assert_not_called()
                ci.main()
            scope, jobs = output.read_text().splitlines()
            self.assertIn(scope, ("docs_only=true", "docs_only=false"))
            self.assertEqual(engine.called, scope == "docs_only=false")
            return scope == "docs_only=true", json.loads(jobs.removeprefix("jobs="))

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
