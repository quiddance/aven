import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ci_swift as ci

INVENTORY = """Build complete! (3.50s)
AvenKitTests.Example/testOne
AvenKitTests.Example/testTwo
AvenCoreTests.anotherTest()
"""
RESULT = """Test Case '-[AvenKitTests.Example testOne]' passed (0.03 seconds).
Test Case '-[AvenKitTests.Example testTwo]' skipped (0.01 seconds).
Test Suite 'All tests' passed at 2026-12-28.
Executed 2 tests, with 1 test skipped and 0 failures (0 unexpected) in 0.040 (0.042) seconds
"""


class SwiftCheckTests(unittest.TestCase):
    def test_both_release_products_and_inventory_precede_unfiltered_run(self):
        def build(cmd, **kwargs):
            if cmd[1] == "test":
                self.assertEqual(cmd, ["swift", "test", "-c", "release", "list"])
                return subprocess.CompletedProcess(cmd, 0, stdout=INVENTORY)
            self.assertTrue(kwargs["check"])
            self.assertEqual(cmd[:5], ["swift", "build", "-c", "release", "--scratch-path"])
            self.assertTrue(Path(cmd[5]).is_dir())
            scratch.append(Path(cmd[5]))
            products.append(cmd[6:])

        products = []
        scratch = []
        with (
            tempfile.TemporaryDirectory() as folder,
            patch.dict(os.environ, GITHUB_STEP_SUMMARY=str(Path(folder) / "summary")),
            patch("sys.stdout", new_callable=io.StringIO),
            patch.object(subprocess, "run", side_effect=build),
            patch.object(ci, "check_private_space") as journal,
            patch.object(subprocess, "Popen") as execute,
        ):
            proc = execute.return_value.__enter__.return_value
            proc.stdout = io.StringIO(RESULT)
            proc.returncode = 0
            ci.run()
            self.assertEqual(products, [["--product", "AvenUI"], ["--product", "CustosGuardian"]])
            journal.assert_called_once_with(scratch[0] / "release/libAvenUI.dylib")
            execute.assert_called_once()
            self.assertEqual(execute.call_args.args[0], ["swift", "test", "-c", "release", "--skip-build"])
            summary = Path(os.environ["GITHUB_STEP_SUMMARY"]).read_text()
            self.assertIn("2 tests, 1 skipped and 0 failed", summary)
            self.assertIn("3.50 s", summary)
            self.assertIn("0.042 s", summary)

    def test_failed_preparation_never_runs_stale_tests(self):
        def build(cmd, **kwargs):
            if cmd[1] == "test":
                return subprocess.CompletedProcess(cmd, int(target == "list"), stdout=INVENTORY)
            if target in cmd:
                raise subprocess.CalledProcessError(1, cmd)

        for target in ("AvenUI", "CustosGuardian", "journal", "list"):
            with (
                self.subTest(target=target),
                patch("sys.stdout", new_callable=io.StringIO),
                patch.object(subprocess, "run", side_effect=build),
                patch.object(ci, "check_private_space") as journal,
                patch.object(subprocess, "Popen") as execute,
            ):
                if target == "journal":
                    journal.side_effect = subprocess.CalledProcessError(1, "journal")
                self.assertRaises(subprocess.CalledProcessError, ci.run)
                execute.assert_not_called()

    def test_same_size_wrong_inventory_and_non_xctest_failure_block_the_gate(self):
        lines = RESULT.splitlines()
        with self.assertRaisesRegex(ValueError, "inventory"):
            ci.report(lines, 0, expected={"AvenKitTests.Example testOne", "AvenKitTests.Example testOther"})
        self.assertRaises(ValueError, ci.report, lines, 1)
