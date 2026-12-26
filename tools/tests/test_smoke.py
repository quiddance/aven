import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import smoke


class SmokeVMTests(unittest.TestCase):
    def test_vm_receives_the_same_runner_and_arguments_and_propagates_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            runner = root / "tools/smoke.py"
            fixtures = runner.parent / "fixtures"
            fixtures.mkdir(parents=True)
            runner.write_text("fixture runner")
            (fixtures / "page.html").write_text("fixture page")
            app = root / "out/Aven.app"
            app.mkdir(parents=True)
            library = app.parent / "component.dylib"
            library.touch()
            args = ["158.0.8127.18", "--pip-only"]
            run = subprocess.run

            def run_command(command, **kwargs):
                if command[0] == "/bin/cp":
                    return run(command, **kwargs)
                (staging,) = (root / ".local/smoke-share").glob("run-*")
                self.assertIn(f'python3 smoke.py "$@" {mode}', command[5])
                self.assertEqual(command[:5], ["/fake/tart", "exec", "aven-test", "/bin/sh", "-c"])
                self.assertEqual(
                    command[6:], ["aven-smoke", f"/Volumes/My Shared Files/aven-smoke/{staging.name}", app.name, *args]
                )
                self.assertTrue((staging / app.name).is_dir())
                self.assertTrue((staging / library.name).is_file())
                self.assertEqual((staging / runner.name).read_text(), "fixture runner")
                self.assertEqual((staging / "fixtures/page.html").read_text(), "fixture page")
                return subprocess.CompletedProcess(command, 7)

            with (
                patch.object(smoke, "__file__", str(runner)),
                patch.object(smoke.shutil, "which", return_value="/fake/tart"),
                patch.object(smoke.subprocess, "run", side_effect=run_command),
            ):
                mode = "--headed"
                self.assertEqual(smoke.run_in_vm("aven-test", app, args), 7)
                mode = "--headless"
                args = ["158.0.8127.18", "--module-settings-only"]
                self.assertEqual(smoke.run_in_vm("aven-test", app, args), 7)
            self.assertEqual(list((root / ".local/smoke-share").glob("run-*")), [])


class SmokeRoutingTests(unittest.TestCase):
    def test_macos_defaults_to_hidden_vm_and_preserves_suite_arguments(self):
        with (
            patch.object(smoke.sys, "platform", "darwin"),
            patch.dict(os.environ, {}, clear=True),
            patch.object(smoke, "run_in_vm", return_value=7) as vm,
            patch.object(smoke, "main") as local,
        ):
            self.assertEqual(smoke.run_cli(["Aven.app", "version", "--pip-only"]), 7)
            vm.assert_called_once_with("aven-test", "Aven.app", ["version", "--pip-only"])
            local.assert_not_called()

    def test_explicit_guest_override_and_headed_opt_in(self):
        with (
            patch.object(smoke.sys, "platform", "darwin"),
            patch.dict(os.environ, {"AVEN_SMOKE_VM": "custom-guest"}),
            patch.object(smoke, "run_in_vm", return_value=0) as vm,
            patch.object(smoke, "main") as local,
        ):
            self.assertEqual(smoke.run_cli(["Aven.app", "version"]), 0)
            vm.assert_called_once_with("custom-guest", "Aven.app", ["version"])
            self.assertEqual(smoke.run_cli(["Aven.app", "version", "--arc-import-only", "--headed"]), 0)
            self.assertEqual(vm.call_count, 1)
            self.assertTrue(local.call_args.kwargs["arc_import_only"])

    def test_missing_vm_tool_stops_before_launching_any_app(self):
        with (
            patch.object(smoke.sys, "platform", "darwin"),
            patch.dict(os.environ, {}, clear=True),
            patch.object(smoke.shutil, "which", return_value=None),
            patch.object(smoke, "main") as local,
        ):
            with self.assertRaisesRegex(RuntimeError, "No host UI was opened"):
                smoke.run_cli(["Aven.app", "version"])
            local.assert_not_called()


class LocalHeadlessTests(unittest.TestCase):
    def test_full_page_requires_own_hidden_suite_and_capable_client(self):
        args = ["Aven.app", "version", "--full-page-only"]
        with (
            patch.dict(os.environ, {}, clear=True),
            patch.object(smoke.subprocess, "Popen") as launch,
            patch.object(smoke.Path, "read_bytes", return_value=b"aven-local-headless-v1"),
        ):
            for other in ("--headed", "--history-only"):
                with self.assertRaisesRegex(ValueError, "hidden mode"):
                    smoke.run_cli([*args, other])
            with self.assertRaisesRegex(RuntimeError, "compatible hidden build"):
                smoke.run_cli(args)
            self.assertEqual(smoke.guest_mode(args[1:]), "--headless")
            launch.assert_not_called()

    def test_folio_is_hidden_and_runs_alone_even_with_a_guest_override(self):
        with (
            patch.dict(os.environ, {"AVEN_SMOKE_VM": "test-guest"}),
            patch.object(smoke, "run_in_vm", return_value=0) as vm,
            patch.object(smoke.subprocess, "Popen") as launch,
        ):
            args = ["Aven.app", "version", "--folio-only"]
            for other in ("--headed", "--history-only", "--private-storage-interactive"):
                with self.assertRaisesRegex(ValueError, "hidden mode"):
                    smoke.run_cli([*args, other])
            with self.assertRaisesRegex(RuntimeError, "hidden mode"):
                smoke.main("Aven.app", "version", folio_only=True)
            smoke.run_cli([*args, "--headless"])
            vm.assert_called_once_with("test-guest", "Aven.app", args[1:])
            self.assertEqual(smoke.guest_mode(vm.call_args.args[2]), "--headless")
            self.assertEqual(smoke.guest_mode(["version", "--pip-only"]), "--headed")
            launch.assert_not_called()

    def test_only_hidden_history_enables_fake_media_permission_and_loopback(self):
        device = "--use-fake-device-for-media-stream"
        self.assertEqual(
            smoke.media_test_switches(headless=True, history_only=True),
            [device, "--use-fake-ui-for-media-stream", "--allow-loopback-in-peer-connection"],
        )
        for headless, history_only in [(False, False), (True, False), (False, True)]:
            self.assertEqual(smoke.media_test_switches(headless=headless, history_only=history_only), [device])

    def test_module_settings_requires_a_dedicated_hidden_example(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(smoke.subprocess, "Popen") as launch:
            app = Path(folder) / "Aven.app"
            binary = app / "Contents/Frameworks/AvenUI.dylib"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"aven-local-headless-v1")
            with self.assertRaisesRegex(RuntimeError, "hidden example"):
                smoke.main(app, "version", module_settings_only=True, headless=True)
            for extra in ["--headed", "--history-only"]:
                with self.assertRaisesRegex(ValueError, "hidden mode"):
                    smoke.run_cli([str(app), "version", "--module-settings-only", extra])
            launch.assert_not_called()

    def test_supported_suites_run_locally_hidden_unless_guest_or_headed_is_explicit(self):
        with (
            patch.object(smoke.sys, "platform", "darwin"),
            patch.dict(os.environ, {}, clear=True),
            patch.object(smoke, "main") as local,
            patch.object(smoke, "run_in_vm") as vm,
        ):
            for suite in smoke.LOCAL_HEADLESS_SUITES:
                smoke.run_cli(["Aven.app", "version", suite])
                self.assertTrue(local.call_args.kwargs["headless"])
            vm.assert_not_called()
            smoke.run_cli(["Aven.app", "version", "--history-only", "--headed"])
            self.assertFalse(local.call_args.kwargs["headless"])

    def test_unsupported_local_suites_and_conflicting_flags_refuse_before_launch(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(smoke, "main") as local:
            for flags in [
                ["--pip-only", "--headless"],
                ["--headless", "--headed"],
                ["--arc-import-only", "--private-storage-interactive", "--headless"],
            ]:
                with self.assertRaises(ValueError):
                    smoke.run_cli(["Aven.app", "version", *flags])
            local.assert_not_called()

    def test_old_binaries_are_rejected_before_any_window_can_open(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "Aven.app"
            library = app / "Contents/Frameworks/AvenUI.dylib"
            library.parent.mkdir(parents=True)
            library.write_bytes(b"old build")
            with self.assertRaisesRegex(RuntimeError, "no app was launched"):
                smoke.require_headless_app(app)
            library.write_bytes(b"supported aven-local-headless-v1 build")
            smoke.require_headless_app(app)
            with self.assertRaisesRegex(RuntimeError, "no app was launched"):
                smoke.require_headless_app(app, folio_only=True)
            for marker in (b"aven-local-headless-folio-v1", b"folio-rich-text"):
                library.write_bytes(b"aven-local-headless-v1 " + marker)
                smoke.require_headless_app(app, folio_only=True)
