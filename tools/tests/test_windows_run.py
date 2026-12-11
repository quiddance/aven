"""Dispatch Windows launch requests without executing a VM or browser."""

import importlib.util
import io
import subprocess
import tempfile
import unittest
from contextlib import redirect_stderr
from pathlib import Path
from unittest.mock import Mock, patch

SPEC = importlib.util.spec_from_file_location("windows_run", Path(__file__).parents[1] / "windows_run.py")
RUN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUN)


class WindowsRunTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.launcher = self.root / "run.ps1"
        self.launcher.write_text("# fixture")
        self.prlctl = self.root / "prlctl"
        self.prlctl.write_text("fixture")
        for name, value in (("LAUNCHER", self.launcher), ("PRLCTL", self.prlctl)):
            change = patch.object(RUN, name, value)
            change.start()
            self.addCleanup(change.stop)

    def test_mac_uses_existing_vm_current_user_and_tracked_shared_launcher(self):
        self.assertEqual(
            RUN.command("Darwin"),
            [
                str(self.prlctl),
                "exec",
                "add74ad3-519a-4a1f-b94c-0e9c200637d1",
                "--current-user",
                "powershell.exe",
                "-NoLogo",
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
                r"\\Mac\AvenSource\platforms\windows\run.ps1",
            ],
        )

    def test_windows_dispatch_never_uses_parallels(self):
        self.prlctl.unlink()
        command = RUN.command("Windows")
        self.assertEqual(command[0], "powershell.exe")
        self.assertEqual(command[-2:], ["-File", str(self.launcher)])
        self.assertNotIn("exec", command)

    def test_missing_launcher_or_parallels_refuses_without_dispatch(self):
        self.prlctl.unlink()
        with self.assertRaisesRegex(RuntimeError, "Parallels"):
            RUN.command("Darwin")
        self.launcher.unlink()
        with self.assertRaisesRegex(RuntimeError, "launcher is missing"):
            RUN.command("Windows")

    def test_unsupported_host_refuses(self):
        with self.assertRaisesRegex(RuntimeError, "macOS.*Windows"):
            RUN.command("Linux")

    def test_launch_status_is_propagated(self):
        with (
            patch.object(RUN.platform, "system", return_value="Darwin"),
            patch.object(RUN.subprocess, "run", return_value=Mock(returncode=17)) as execute,
        ):
            self.assertEqual(RUN.main([]), 17)
        execute.assert_called_once_with(RUN.command("Darwin"), check=False, timeout=30)

    def test_timeout_reports_possible_running_app_without_retry(self):
        with (
            patch.object(RUN.platform, "system", return_value="Darwin"),
            patch.object(RUN.subprocess, "run", side_effect=subprocess.TimeoutExpired("fixture", 30)) as execute,
            self.assertRaisesRegex(RuntimeError, "Aven may already be running"),
        ):
            RUN.main([])
        execute.assert_called_once_with(RUN.command("Darwin"), check=False, timeout=30)

    def test_build_option_is_not_supported_and_never_dispatches(self):
        with (
            patch.object(subprocess, "run") as execute,
            redirect_stderr(io.StringIO()),
            self.assertRaises(SystemExit) as error,
        ):
            RUN.main(["--build"])
        self.assertEqual(error.exception.code, 2)
        execute.assert_not_called()


if __name__ == "__main__":
    unittest.main()
