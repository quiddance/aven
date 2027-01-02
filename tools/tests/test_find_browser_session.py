import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "eidos-find-probe/browser/mac.py"
spec = importlib.util.spec_from_file_location("mac_find_browser", SCRIPT)
browser = importlib.util.module_from_spec(spec)
spec.loader.exec_module(browser)


class FindSessionTests(unittest.TestCase):
    def test_standalone_entry_supervises_the_requested_mode_and_propagates_failure(self):
        with (
            patch.object(sys, "argv", [str(SCRIPT), "--chromium-journey"]),
            patch.object(browser.build_sessions, "current", return_value=None),
            patch.object(browser.build_sessions, "run", return_value=7) as supervise,
            patch.object(browser, "build") as build,
            self.assertRaises(SystemExit) as error,
        ):
            browser.main()
        self.assertEqual(error.exception.code, 7)
        supervise.assert_called_once_with(
            browser.ROOT, "Mac Find probe", [sys.executable, "-B", str(SCRIPT), "--chromium-journey"]
        )
        build.assert_not_called()

    def test_invalid_ownership_stops_before_build_or_relaunch(self):
        with (
            patch.object(sys, "argv", [str(SCRIPT)]),
            patch.object(browser.build_sessions, "current", side_effect=ValueError("Unowned build session")),
            patch.object(browser.build_sessions, "run") as supervise,
            patch.object(browser, "build") as build,
            self.assertRaisesRegex(ValueError, "Unowned"),
        ):
            browser.main()
        supervise.assert_not_called()
        build.assert_not_called()

    def test_owned_session_uses_fresh_private_stage(self):
        with (
            tempfile.TemporaryDirectory() as directory,
            patch.object(sys, "argv", [str(SCRIPT), "--build-tests"]),
            patch.object(browser, "ROOT", Path(directory)),
            patch.object(browser.build_sessions, "current", return_value=Path(directory)),
            patch.object(browser, "git", return_value=str(Path(directory) / ".git")),
            patch.object(browser, "build") as build,
        ):
            stage = Path(directory) / "stage"
            stage.mkdir()
            browser.main()
            build.assert_called_once_with(stage / "find-browser", True, False)
            with self.assertRaises(FileExistsError):
                browser.main()
