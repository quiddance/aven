import os
import subprocess
import tarfile
import tempfile
import threading
import unittest
from http.client import HTTPConnection
from http.server import ThreadingHTTPServer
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
            (app / "link").symlink_to("../component.dylib")
            args = ["158.0.8127.18", "--pip-only"]
            run = subprocess.run

            def run_command(command, **kwargs):
                if command[0] == "/usr/bin/tar":
                    return run(command, **kwargs)
                (staging,) = (root / ".local/smoke-share").glob("run-*")
                self.assertIn(f'python3 smoke.py "$@" {mode}', command[5])
                self.assertEqual(command[:5], ["/fake/tart", "exec", "aven-test", "/bin/sh", "-c"])
                self.assertEqual(
                    command[6:], ["aven-smoke", f"/Volumes/My Shared Files/aven-smoke/{staging.name}", app.name, *args]
                )
                self.assertIn('codesign --verify --deep --strict "$1"', command[5])
                with tarfile.open(staging / "runtime.tar") as archive:
                    entries = {entry.name.removeprefix("./"): entry for entry in archive}
                    self.assertTrue(entries[app.name].isdir())
                    self.assertEqual(entries[app.name + "/link"].linkname, "../component.dylib")
                    self.assertTrue(entries[library.name].isfile())
                    self.assertEqual(archive.extractfile(entries[runner.name]).read(), b"fixture runner")
                    self.assertEqual(archive.extractfile(entries["fixtures/page.html"]).read(), b"fixture page")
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

    def test_cosmetic_requires_own_hidden_suite_and_capable_client(self):
        args = ["Aven.app", "version", "--cosmetic-only"]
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

    def test_virtual_media_is_opt_in_for_the_full_guest_suite_only(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(smoke, "main") as local:
            self.assertEqual(smoke.guest_mode(["version"]), "--headed")
            os.environ["AVEN_SMOKE_VM_MEDIA"] = "1"
            self.assertEqual(smoke.guest_mode(["version"]), "--headed --virtual-media")
            self.assertEqual(smoke.guest_mode(["version", "--history-only"]), "--headed")
            self.assertEqual(smoke.guest_mode(["version", "--full-page-only"]), "--headless")
            smoke.run_cli(["Aven.app", "version", "--headed"])
            self.assertFalse(local.call_args.kwargs["virtual_media"])
            with self.assertRaises(ValueError):
                smoke.run_cli(["Aven.app", "version", "--history-only", "--virtual-media"])

    def test_explicit_virtual_media_requires_macos_virtualization(self):
        args = ["Aven.app", "version", "--headed", "--virtual-media"]
        with (
            patch.object(smoke.sys, "platform", "darwin"),
            patch.object(smoke.subprocess, "check_output", return_value="0\n") as probe,
            patch.object(smoke, "main") as local,
        ):
            with self.assertRaisesRegex(ValueError, "disposable guest"):
                smoke.run_cli(args)
            local.assert_not_called()
            probe.return_value = "1\n"
            smoke.run_cli(args)
            self.assertTrue(local.call_args.kwargs["virtual_media"])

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


class RendererFixtureTests(unittest.TestCase):
    def test_navigation_receiver_checks_exact_request_and_referrer(self):
        with ThreadingHTTPServer(("127.0.0.1", 0), smoke.Fixture) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                clean = "/navigation-land?keep=%2f%26&keep=one+two"
                for method, path, headers, status, title in [
                    ("GET", clean, {}, 200, "clean"),
                    ("GET", clean, {"Referer": "https://example.test/"}, 200, "unexpected-referrer"),
                    ("GET", clean.replace("%2f", "%2F"), {}, 404, None),
                    ("GET", "/navigation-land?keep=one+two&keep=%2f%26", {}, 404, None),
                    ("POST", "/navigation-post?gclid=x", {}, 200, "posted-with-id"),
                ]:
                    with self.subTest(path=path):
                        client = HTTPConnection(*server.server_address, timeout=5)
                        try:
                            client.request(method, path, headers=headers)
                            response = client.getresponse()
                            self.assertEqual(response.status, status)
                            if title:
                                self.assertEqual(response.read().decode(), f"<title>{title}</title>")
                        finally:
                            client.close()
            finally:
                server.shutdown()
                worker.join()

    def test_extension_frames_are_available_without_changing_the_default_page(self):
        with ThreadingHTTPServer(("127.0.0.1", 0), smoke.Fixture) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                for path in ["/", "/extension-frames", "/"]:
                    client = HTTPConnection(*server.server_address, timeout=5)
                    try:
                        client.request("GET", path)
                        response = client.getresponse()
                        self.assertEqual(response.status, 200)
                        html = response.read().decode()
                    finally:
                        client.close()
                    if path == "/":
                        self.assertNotIn("<iframe", html)
                        self.assertIn("next-empty", html)
                    else:
                        self.assertEqual(html.count("<iframe"), 2)
                        self.assertIn('src="/extension-login"', html)
                        self.assertIn(f'src="http://localhost:{server.server_port}/extension-login"', html)
            finally:
                server.shutdown()
                worker.join()
