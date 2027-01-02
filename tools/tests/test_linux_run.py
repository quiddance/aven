"""Preview replacement must preserve a running build on failure and user data."""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("linux_run", Path(__file__).parents[1] / "linux_run.py")
RUN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUN)


class LinuxRunTests(unittest.TestCase):
    def test_desktop_identity_matches_window_and_preserves_service_launch(self):
        with tempfile.TemporaryDirectory() as temporary, patch.dict(RUN.os.environ, {"XDG_DATA_HOME": temporary}):
            root = Path(temporary)
            RUN.install_desktop_identity()
            desktop = (root / "applications/aven.desktop").read_text()
            self.assertIn("Icon=aven\n", desktop)
            self.assertIn(f"Exec=/usr/bin/systemctl --user start {RUN.SERVICE}\n", desktop)
            self.assertIn("StartupWMClass=Aven\n", desktop)
            source = (RUN.ROOT / "platforms/linux/chromium/window.cc").read_text()
            self.assertIn('params.wayland_app_id = "aven";', source)
            self.assertIn('params.wm_class_class = "Aven";', source)
            icon = root / "icons/hicolor/256x256/apps/aven.png"
            self.assertEqual(icon.read_bytes(), (RUN.ROOT / "platforms/linux/assets/aven.png").read_bytes())
            icon.unlink()
            icon.symlink_to(root / "unrelated")
            with self.assertRaisesRegex(ValueError, "symlink"):
                RUN.install_desktop_identity()
            self.assertFalse((root / "unrelated").exists())

    def host_artifact(self, root):
        directory = root / ".local/linux-cross/runtime-staging"
        directory.mkdir(parents=True)
        header = b"\x7fELF\x02\x01" + bytes(12) + (183).to_bytes(2, "little")
        names = ("chrome", "libAvenCoreDesktopBridge.so", "custos-owner", "gocryptfs", "libui_ozone.so")
        for name in names:
            (directory / name).write_bytes(header + name.encode())
            (directory / name).chmod(0o755)
        receipt = {
            "files": {name: RUN.digest(directory / name) for name in names},
            "entries": sorted(names),
            "coreConfiguration": "release",
            "buildHost": "Darwin",
            "architecture": "arm64",
        }
        (directory / RUN.MARKER).write_text(json.dumps(receipt))
        return directory

    def test_host_transfer_checks_every_file_and_preserves_existing_staging(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = self.host_artifact(root)
            stage = root / "guest"
            stage.mkdir()
            with (
                patch.object(RUN, "ROOT", root),
                patch.dict(RUN.sys.modules, package_update=SimpleNamespace(check_linux_vault=lambda *_: None)),
            ):
                with (
                    patch.object(RUN.shutil, "disk_usage", return_value=SimpleNamespace(free=0)),
                    self.assertRaisesRegex(RuntimeError, "guest disk space"),
                ):
                    RUN.stage_host_build(stage, source)
                self.assertFalse((stage / "runtime-staging").exists())
                result = RUN.stage_host_build(stage, source)
                self.assertEqual(result, RUN.verify_runtime(source)["files"])
                candidate = stage / "runtime-staging"
                self.assertNotEqual((source / "chrome").stat().st_ino, (candidate / "chrome").stat().st_ino)
                self.assertEqual((candidate / "chrome").stat().st_mode & 0o777, 0o755)
                with self.assertRaisesRegex(RuntimeError, "existing staging"):
                    RUN.stage_host_build(stage, source)
                (source / "libAvenCoreDesktopBridge.so").write_bytes(b"stale debug Core")
                with self.assertRaises(ValueError):
                    RUN.verify_host_artifact(source)
                self.assertEqual(RUN.digest(candidate / "chrome"), result["chrome"])

    def test_host_artifact_rejects_debug_core_wrong_architecture_and_unhashed_files(self):
        for field, value in (("coreConfiguration", "debug"), ("architecture", "x64"), ("buildHost", "Linux")):
            with self.subTest(field=field), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                source = self.host_artifact(root)
                receipt = json.loads((source / RUN.MARKER).read_text())
                receipt[field] = value
                (source / RUN.MARKER).write_text(json.dumps(receipt))
                with self.assertRaisesRegex(ValueError, "macOS-built"):
                    RUN.verify_host_artifact(source)
        with tempfile.TemporaryDirectory() as temporary:
            source = self.host_artifact(Path(temporary))
            (source / "extra.so").write_bytes(b"unverified")
            receipt = json.loads((source / RUN.MARKER).read_text())
            receipt["entries"].append("extra.so")
            (source / RUN.MARKER).write_text(json.dumps(receipt))
            with self.assertRaises(ValueError):
                RUN.verify_host_artifact(source)

    def test_unqualified_host_build_never_launches_a_guest_command(self):
        with tempfile.TemporaryDirectory() as temporary:
            with (
                patch.object(RUN, "ROOT", Path(temporary)),
                patch.object(RUN.platform, "system", return_value="Darwin"),
                patch.object(RUN, "run") as run,
                self.assertRaisesRegex(RuntimeError, "not yet qualified"),
            ):
                RUN.main(["--build"])
        run.assert_not_called()

    def test_host_build_rechecks_inputs_before_installation(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            work = root / ".local/linux-cross"
            work.mkdir(parents=True)
            builder = work / "preview-build.py"
            builder.write_text("# qualified fixture")
            baseline = root / "baseline"
            baseline.write_text("qualified input")
            (work / "preview-qualification.json").write_text(
                json.dumps(
                    {
                        "qualified": True,
                        "builderSHA256": RUN.digest(builder),
                        "python": "baseline",
                        "baseline": {"baseline": RUN.digest(baseline)},
                    }
                )
            )
            with (
                patch.object(RUN, "ROOT", root),
                patch.object(RUN, "run", side_effect=lambda *_args, **_kwargs: baseline.write_text("drift")),
                patch.object(RUN, "verify_host_artifact") as verify,
                self.assertRaisesRegex(ValueError, "baseline changed"),
            ):
                RUN.build_on_host()
            verify.assert_not_called()

    def test_host_lock_covers_build_and_transfer(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)

            def assert_locked(*_args, **_kwargs):
                with (root / ".local/linux-cross/preview.lock").open("a") as second:
                    with self.assertRaises(BlockingIOError):
                        RUN.fcntl.flock(second, RUN.fcntl.LOCK_EX | RUN.fcntl.LOCK_NB)
                return root / ".local/linux-cross/runtime-staging"

            with (
                patch.object(RUN, "ROOT", root),
                patch.object(RUN.platform, "system", return_value="Darwin"),
                patch.object(RUN, "build_on_host", side_effect=assert_locked) as build,
                patch.object(RUN, "run", side_effect=assert_locked) as transfer,
                patch.object(RUN, "record_host_install") as record,
            ):
                RUN.main(["--build"])
            build.assert_called_once()
            transfer.assert_called_once()
            record.assert_called_once()

    def runtime(self, root, name, value):
        directory = root / name
        directory.mkdir()
        (directory / "chrome").write_text(value)
        (directory / RUN.MARKER).write_text(
            json.dumps({"files": {"chrome": RUN.digest(directory / "chrome")}, "entries": ["chrome"]})
        )
        return directory

    def test_process_scope_excludes_other_browsers_and_children(self):
        self.assertTrue(RUN.browser_process(["chrome", "--aven-desktop"]))
        self.assertFalse(RUN.browser_process(["chrome", "--aven-desktop", "--type=renderer"]))
        self.assertFalse(RUN.browser_process(["chrome", "https://example.test"]))
        self.assertFalse(RUN.browser_process(["firefox"]))
        self.assertTrue(RUN.browser_process(["/path/chrome --aven-desktop --aven-desktop-swift", ""]))
        self.assertFalse(RUN.browser_process(["/path/chrome --aven-desktop --type=renderer", ""]))
        self.assertFalse(RUN.browser_process(["unrelated process's title", ""]))

    def test_promotion_keeps_previous_working_build_and_profile(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.runtime(root, "runtime", "working")
            self.runtime(root, "runtime-staging", "new")
            self.runtime(root, "runtime-rollback", "older")
            (root / "profile").mkdir()
            (root / "profile/user-data").write_text("preserve")
            RUN.promote(root)
            self.assertEqual((root / "runtime/chrome").read_text(), "new")
            self.assertEqual((root / "runtime-rollback/chrome").read_text(), "working")
            self.assertEqual((root / "profile/user-data").read_text(), "preserve")

    def test_modified_or_unknown_rollback_is_not_deleted(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.runtime(root, "runtime", "working")
            self.runtime(root, "runtime-staging", "new")
            rollback = self.runtime(root, "runtime-rollback", "older")
            (rollback / "chrome").write_text("unknown")
            with self.assertRaises(ValueError):
                RUN.promote(root)
            self.assertEqual((root / "runtime/chrome").read_text(), "working")
            self.assertEqual((rollback / "chrome").read_text(), "unknown")

    def test_unknown_file_in_rollback_is_preserved(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.runtime(root, "runtime", "working")
            self.runtime(root, "runtime-staging", "new")
            rollback = self.runtime(root, "runtime-rollback", "older")
            (rollback / "user-file").write_text("preserve")
            with self.assertRaises(ValueError):
                RUN.promote(root)
            self.assertEqual((rollback / "user-file").read_text(), "preserve")

    def test_empty_generated_extensions_directory_does_not_block_replacement(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = self.runtime(Path(temporary), "runtime", "working")
            (directory / "extensions").mkdir()
            RUN.verify_owned(directory)
            receipt = json.loads((directory / RUN.MARKER).read_text())
            receipt["entries"].append("extensions")
            (directory / RUN.MARKER).write_text(json.dumps(receipt))
            RUN.verify_owned(directory)
            (directory / "extensions/user-file").write_text("preserve")
            with self.assertRaises(ValueError):
                RUN.verify_owned(directory)

    def test_build_failure_never_stops_preview(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / ".config").mkdir()
            (root / ".config/aven-linux-run.json").write_text(
                json.dumps({"stage": str(root), "cryptoSource": str(root), "baseline": {}})
            )
            with (
                patch.dict(RUN.os.environ),
                patch.object(Path, "home", return_value=root),
                patch.object(RUN.platform, "system", return_value="Linux"),
                patch.object(RUN.platform, "machine", return_value="aarch64"),
                patch.object(RUN, "stage_host_build", side_effect=RuntimeError("transfer failed")),
                patch.object(RUN, "stop_browsers") as stop,
                self.assertRaisesRegex(RuntimeError, "transfer failed"),
            ):
                RUN.main(["--install", str(root / "host")])
            stop.assert_not_called()

    def test_failed_start_restores_previous_build(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / ".config").mkdir()
            (root / ".config/aven-linux-run.json").write_text(
                json.dumps({"stage": str(root), "cryptoSource": str(root), "baseline": {}})
            )
            self.runtime(root, "runtime", "working")
            self.runtime(root, "runtime-staging", "new")
            with (
                patch.dict(RUN.os.environ),
                patch.object(Path, "home", return_value=root),
                patch.object(RUN.platform, "system", return_value="Linux"),
                patch.object(RUN.platform, "machine", return_value="aarch64"),
                patch.object(RUN, "stage_host_build", return_value={}),
                patch.object(RUN, "stop_browsers"),
                patch.object(RUN, "run"),
                patch.object(RUN, "start_browser", side_effect=[RuntimeError("start failed"), 123]) as start,
                self.assertRaisesRegex(RuntimeError, "start failed"),
            ):
                RUN.main(["--install", str(root / "host")])
            self.assertEqual(start.call_count, 2)
            self.assertEqual((root / "runtime/chrome").read_text(), "working")
            self.assertEqual((root / "runtime-staging/chrome").read_text(), "new")

    def test_run_launches_existing_build_without_compiling_or_promoting(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / ".config").mkdir()
            (root / ".config/aven-linux-run.json").write_text(json.dumps({"stage": str(root)}))
            current = self.runtime(root, "runtime", "latest successful build")
            (current / "extensions").mkdir()
            self.runtime(root, "runtime-staging", "unfinished candidate")
            with (
                patch.dict(RUN.os.environ),
                patch.object(Path, "home", return_value=root),
                patch.object(RUN.platform, "system", return_value="Linux"),
                patch.object(RUN.platform, "machine", return_value="aarch64"),
                patch.object(RUN, "stage_host_build") as build,
                patch.object(RUN, "promote") as promote,
                patch.object(RUN, "stop_browsers") as stop,
                patch.object(RUN, "start_browser", return_value=123) as start,
            ):
                RUN.main([])
            build.assert_not_called()
            promote.assert_not_called()
            stop.assert_called_once()
            start.assert_called_once()
            self.assertEqual((current / "chrome").read_text(), "latest successful build")
            self.assertTrue((current / "extensions").is_dir())
            self.assertEqual(json.loads((root / "preview-run.json").read_text())["pid"], 123)

    def test_host_builds_locally_and_forwards_only_installation(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        artifact = Path(temp.name) / ".local/linux-cross/runtime-staging"
        with (
            patch.object(RUN, "ROOT", Path(temp.name)),
            patch.object(RUN.platform, "system", return_value="Darwin"),
            patch.object(RUN, "build_on_host", return_value=artifact) as build,
            patch.object(RUN, "run") as run,
            patch.object(RUN, "record_host_install") as record,
        ):
            RUN.main([])
            record.assert_not_called()
            build.assert_not_called()
            self.assertNotIn("--build", run.call_args.args)
            RUN.main(["--build"])
            build.assert_called_once()
            record.assert_called_once_with(artifact)
            self.assertEqual(run.call_args.args[-2], "--install")
            self.assertNotIn("--build", run.call_args.args)

    def test_failed_guest_install_does_not_authorize_host_retirement(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            artifact = self.host_artifact(root)
            with (
                patch.object(RUN, "ROOT", root),
                patch.object(RUN.platform, "system", return_value="Darwin"),
                patch.object(RUN, "build_on_host", return_value=artifact),
                patch.object(RUN, "run", side_effect=RuntimeError("guest failed")),
                self.assertRaisesRegex(RuntimeError, "guest failed"),
            ):
                RUN.main(["--build"])
            self.assertFalse((artifact.parent / "installed-host.json").exists())
            with patch.object(RUN, "verify_host_artifact"):
                RUN.record_host_install(artifact)
            self.assertEqual(
                json.loads((artifact.parent / "installed-host.json").read_text())["markerSHA256"],
                RUN.digest(artifact / RUN.MARKER),
            )

    def test_guest_compile_is_refused_before_touching_preview(self):
        with (
            patch.object(RUN.platform, "system", return_value="Linux"),
            patch.object(RUN, "run") as run,
            patch.object(RUN, "stop_browsers") as stop,
            self.assertRaisesRegex(RuntimeError, "VM builds are disabled"),
        ):
            RUN.main(["--build"])
        run.assert_not_called()
        stop.assert_not_called()

    def test_failed_rename_restores_current(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.runtime(root, "runtime", "working")
            candidate = self.runtime(root, "runtime-staging", "new")
            original = Path.rename

            def rename(path, destination):
                if path == candidate:
                    raise OSError("fixture rename failure")
                return original(path, destination)

            with patch.object(Path, "rename", rename), self.assertRaises(OSError):
                RUN.promote(root)
            self.assertEqual((root / "runtime/chrome").read_text(), "working")

    def test_source_sync_removes_deleted_sources_but_not_build_cache(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source, mirror = root / "source", root / "mirror"
            source.mkdir()
            mirror.mkdir()
            (source / "new.rs").write_text("new")
            (mirror / "removed.rs").write_text("old")
            (root / "target").mkdir()
            (root / "target/cache").write_text("cache")
            RUN.copy_sources(source, mirror)
            self.assertFalse((mirror / "removed.rs").exists())
            self.assertEqual((mirror / "new.rs").read_text(), "new")
            self.assertEqual((root / "target/cache").read_text(), "cache")


if __name__ == "__main__":
    unittest.main()
