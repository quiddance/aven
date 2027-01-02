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
            patch.object(browser, "ROOT", Path(directory).resolve()),
            patch.object(browser.build_sessions, "current", return_value=Path(directory).resolve()),
            patch.object(browser.build_sessions, "common", return_value=Path(directory).resolve()),
            patch.object(browser, "build") as build,
        ):
            stage = Path(directory).resolve() / "stage"
            stage.mkdir()
            browser.main()
            build.assert_called_once_with(stage / "find-browser", True, False)
            with self.assertRaises(FileExistsError):
                browser.main()

    def test_overrides_configured_cargo_directories(self):
        slot = Path("/session/stage/find-browser")
        for name in ("CARGO_TARGET_DIR", "CARGO_BUILD_TARGET_DIR", "CARGO_BUILD_BUILD_DIR"):
            with self.subTest(name=name), patch.dict(browser.os.environ, {name: "/external"}):
                self.assertEqual(browser.isolated_env(slot)[name], str(slot / "cargo"))

    def test_redirected_worktree_cannot_create_a_lock(self):
        with (
            tempfile.TemporaryDirectory() as directory,
            patch.object(sys, "argv", [str(SCRIPT)]),
            patch.object(browser, "ROOT", Path(directory).resolve() / "worktree"),
            patch.object(browser.build_sessions, "common", return_value=browser.ROOT),
            patch.object(browser.build_sessions, "current", return_value=Path(directory).resolve()),
            patch.object(browser, "build") as build,
        ):
            browser.ROOT.mkdir()
            (Path(directory).resolve() / "stage").mkdir()
            (browser.ROOT / ".local").symlink_to(directory)
            with self.assertRaisesRegex(ValueError, "Unsafe directory"):
                browser.main()
            self.assertFalse((Path(directory).resolve() / "engine-operation.lock").exists())
            build.assert_not_called()
