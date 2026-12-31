import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_desktop_components as checks


class DesktopComponentTests(unittest.TestCase):
    def test_swift_requires_passing_case_in_every_approved_class_and_completion(self):
        lines = [f"Test Case '-[{suite} testExample]' passed (0.01 seconds)." for suite in checks.SWIFT]
        lines.append("Test Suite 'Selected tests' passed at 2026-12-31.")
        count = len(checks.SWIFT)
        lines.append(f"Executed {count} tests, with 0 failures (0 unexpected)")
        output = "\n".join(lines)
        self.assertEqual(checks.swift_count(output), len(checks.SWIFT))
        for bad in [
            "\n".join(lines[1:]),
            "\n".join(lines[:-1]),
            "\n".join(lines[:-2] + lines[-1:]),
            output.replace(f"{count} tests", f"{count + 1} tests"),
            output.replace("0 failures", "1 failure"),
            output.replace("0 unexpected", "1 unexpected"),
            output.replace("0 failures", "1 test skipped and 0 failures"),
            lines[0] + "\n" + output,
            output.replace("passed", "skipped", 1),
            lines[0].replace("testExample", "testOther").replace("passed", "skipped") + "\n" + output,
            output.replace("passed", "failed", 1),
            output + "\nTest Case '-[AvenUITests.Example testWindow]' passed (0.01 seconds).",
        ]:
            with self.assertRaises(ValueError):
                checks.swift_count(bad)

    def test_swift_filter_is_always_anchored(self):
        with patch.object(checks, "run", return_value="") as run, self.assertRaises(ValueError):
            checks.check_swift()
        args = run.call_args.args
        pattern = args[args.index("--filter") + 1]
        for suite in checks.SWIFT:
            self.assertIsNotNone(re.search(pattern, suite + "/testExample"))
            self.assertIsNone(re.search(pattern, suite + "Extra/testWindow"))
            self.assertIsNone(re.search(pattern, "Other." + suite + "/testWindow"))
        self.assertIsNone(re.search(pattern, "AvenUITests.SettingsWindowTests/testWindow"))

    def test_rust_requires_executed_tests_not_just_a_build(self):
        passed = "test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out"
        zero = passed.replace("3 passed", "0 passed")
        self.assertEqual(checks.rust_count(zero + "\n" + passed), 3)
        for bad in [
            "",
            zero,
            "Build complete!",
            passed + "\ntest result: FAILED.",
            passed + "\n Running tests/host.rs\n" + zero,
        ]:
            with self.assertRaises(ValueError):
                checks.rust_count(bad)

    def test_locked_default_and_full_checks_include_windows(self):
        with patch.object(checks, "run", return_value="test result: ok. 1 passed; 0 failed;") as run:
            checks.check_rust("platforms/desktop/desktop-view")
        commands = [call.args for call in run.call_args_list]
        self.assertEqual([cmd[1] for cmd in commands], ["test", "check", "test", "check"])
        for index, cmd in enumerate(commands):
            self.assertIn("--offline", cmd)
            self.assertIn("--locked", cmd)
            self.assertEqual("--all-features" in cmd, index >= 2)
            self.assertEqual(checks.WINDOWS in cmd, cmd[1] == "check")

    def test_wrong_or_dirty_checkout_cannot_start_suites(self):
        with tempfile.TemporaryDirectory() as temporary:
            parent = Path(temporary)
            for name in ["aven", "eidos", "custos"]:
                (parent / name).mkdir()
            with (
                patch.object(checks, "ROOT", parent / "aven"),
                patch.dict(checks.os.environ, {}, clear=True),
                patch.object(checks.folio_build, "verify", side_effect=[None, ValueError("dirty")]) as verify,
                patch.object(checks, "check_swift") as swift,
                patch.object(checks, "check_rust") as rust,
                patch.object(sys, "argv", ["check"]),
                self.assertRaises(SystemExit),
            ):
                checks.main()
            self.assertEqual(verify.call_args_list[0].args, ((parent / "eidos").resolve(), checks.EIDOS))
            self.assertEqual(
                verify.call_args_list[1].args, ((parent / "custos").resolve(), checks.folio_build.pins()["custos"])
            )
            swift.assert_not_called()
            rust.assert_not_called()

    def test_wrong_sdk_and_process_failure_are_fatal(self):
        with patch.dict(checks.os.environ, {"AVEN_FOLIO_SDK": "/other"}), self.assertRaises(ValueError):
            checks.verify_inputs()
        result = subprocess.CompletedProcess([], 1, stdout="test result: ok. 1 passed; 0 failed;")
        with patch.object(subprocess, "run", return_value=result), self.assertRaises(subprocess.CalledProcessError):
            checks.run("cargo", "test")
