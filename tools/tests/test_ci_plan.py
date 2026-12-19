import subprocess
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ci_plan as ci


class CheckPlanTests(unittest.TestCase):
    def test_scope(self):
        self.assertFalse(any(ci.classify(["docs/FAQ.md", "changes/topic.md"]).values()))
        for path, names in [
            ("platforms/macos/Sources/AvenUI/UI.swift", {"mac"}),
            ("updater/main.go", {"updater", "mac"}),
            ("network/vpn/main.go", {"vpn", "mac"}),
            ("Package.swift", {"core", "mac"}),
            ("chromium/adblock/src/lib.rs", {"native", "mac", "adblock"}),
            ("platforms/macos/chromium/lock.json", {"native", "mac"}),
            ("tools/engine.py", {"native", "mac", "tooling"}),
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
        from unittest.mock import patch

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
