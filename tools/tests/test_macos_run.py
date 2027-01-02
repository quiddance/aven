"""Keep Mac launch/profile identity and development replacement failure paths safe."""

import importlib.util
import io
import json
import plistlib
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, call, patch

TOOLS = Path(__file__).parents[1]
sys.path.insert(0, str(TOOLS))
SPEC = importlib.util.spec_from_file_location("macos_run", TOOLS / "macos_run.py")
RUN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUN)


class PersonalLaunchPathTests(unittest.TestCase):
    def test_install_location(self):
        self.assertEqual(RUN.INSTALLED, Path("/Applications/Aven.app"))


class MacRunTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.local = self.root / ".local"
        self.local.mkdir()
        for key, value in {
            "ROOT": self.root,
            "LOCAL": self.local,
            "INSTALLED": self.root / "system/Applications/Aven.app",
            "RUN": self.local / "macos-run",
            "STATE": self.local / "current.json",
            "ROLLBACK": self.local / "rollback.json",
            "PENDING": self.local / "pending.json",
            "SLOTS": [self.local / name for name in ("b", "a", "c")],
        }.items():
            change = patch.object(RUN, key, value)
            change.start()
            self.addCleanup(change.stop)
        self.journal = self.enterContext(patch.object(RUN, "check_private_space"))
        self.enterContext(patch.object(RUN, "processes", return_value=[]))
        RUN.RUN.mkdir()
        self.base = self.snapshot("a", "old")
        RUN.INSTALLED.parent.mkdir(parents=True)
        RUN.INSTALLED.symlink_to(self.base["app"])
        RUN.STATE.write_text(json.dumps(self.base))
        (self.local / "profile").mkdir()
        (self.local / "profile/user-data").write_text("preserve")

    def snapshot(self, slot, content):
        app = self.local / slot / "out/Aven.app"
        for name in ("Contents/MacOS/Aven", "Contents/Frameworks/AvenUI.dylib", "Contents/Helpers/CustosGuardian"):
            path = app / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        (app / "Contents/Info.plist").write_bytes(
            plistlib.dumps(
                {"AvenDevelopmentBuild": True, "CFBundleIdentifier": "dev.aven.browser", "CFBundleExecutable": "Aven"}
            )
        )
        return {
            "app": str(app),
            "artifacts": RUN.engine.artifacts(app),
            "launch_profile": str(self.local / "profile"),
            "launch_workspace": str(self.local / "workspace.json"),
            "launch_arguments": [],
            "runtime_entries": RUN.inventory(app.parent),
        }

    def invoke(self, *arguments):
        with (
            patch.object(sys, "argv", ["macos_run.py", *arguments]),
            patch.object(RUN, "require_python"),
            patch.object(RUN.platform, "system", return_value="Darwin"),
            patch.object(RUN.platform, "machine", return_value="arm64"),
        ):
            return RUN.main()

    def test_run_uses_saved_profile_and_never_builds_or_stops(self):
        with (
            patch.object(RUN, "stage") as stage,
            patch.object(RUN, "stop") as stop,
            patch.object(RUN, "launch") as launch,
        ):
            self.assertEqual(self.invoke(), 0)
        self.journal.assert_not_called()
        stage.assert_not_called()
        stop.assert_not_called()
        self.assertEqual(launch.call_args.args[0]["launch_profile"], self.base["launch_profile"])
        self.assertEqual(launch.call_args.args[0]["launch_workspace"], self.base["launch_workspace"])

    def test_saved_widevine_opt_in_is_retired_without_changing_receipt(self):
        self.base["launch_arguments"] = ["--aven-enable-widevine"]
        RUN.STATE.write_text(json.dumps(self.base))
        snapshot = RUN.read_snapshot()
        self.assertEqual(snapshot["launch_arguments"], [])
        self.assertEqual(json.loads(RUN.STATE.read_text())["launch_arguments"], ["--aven-enable-widevine"])
        with self.assertRaisesRegex(ValueError, "Unrecognized saved launch argument"):
            RUN.validate({**snapshot, "launch_arguments": ["--unknown"]})

    def test_system_python_finds_a_versioned_homebrew_interpreter(self):
        interpreter = self.root / "python3.14"
        interpreter.write_text("fixture")
        with (
            patch.object(RUN.sys, "version_info", (3, 9)),
            patch.object(Path, "glob", return_value=[interpreter]),
            patch.object(Path, "is_file", lambda path: path == interpreter),
            patch.object(RUN.subprocess, "run", return_value=Mock(returncode=0)),
            patch.object(RUN.os, "execv", side_effect=RuntimeError("exec")) as execute,
            self.assertRaisesRegex(RuntimeError, "exec"),
        ):
            RUN.require_python()
        self.assertEqual(Path(execute.call_args.args[0]), interpreter)

    def test_running_instance_is_activated_without_starting_another_process(self):
        with (
            patch.object(RUN, "processes", return_value=[123]),
            patch.object(RUN, "application_control") as control,
            patch.object(RUN, "register_application") as register,
            patch.object(RUN.subprocess, "Popen") as spawn,
        ):
            self.assertEqual(RUN.launch(self.base), 123)
        control.assert_called_once_with("activate", 123, self.base["app"])
        register.assert_called_once_with(self.base)
        spawn.assert_not_called()

    def test_registration_retires_only_inactive_local_browser_registrations(self):
        old = self.snapshot("b", "old")
        active = self.snapshot("c", "active")
        outside = self.root / "other/Aven.app"
        probe = self.local / "probe/AvenCryptoProbe.app"
        before = {
            "apps": [old["app"], active["app"], str(outside), str(probe), self.base["app"]],
            "defaults": {
                "https": {"bundle": "dev.aven.browser", "app": old["app"]},
                "http": {"bundle": "com.apple.Safari", "app": "/Applications/Safari.app"},
            },
        }
        after = {
            "preferred": self.base["app"],
            "apps": [self.base["app"], active["app"], str(outside), str(probe)],
            "defaults": {
                "https": {"bundle": "dev.aven.browser", "app": self.base["app"]},
                "http": before["defaults"]["http"],
            },
        }
        inventory = RUN.inventory(self.local)
        with (
            patch.object(RUN, "application_registration", side_effect=[before, after]),
            patch.object(RUN, "processes", side_effect=lambda app, **_: [] if str(app) == old["app"] else [123]),
            patch.object(RUN.subprocess, "run") as run,
        ):
            RUN.register_application(self.base)
        self.assertEqual(
            [args.args[0][-2:] for args in run.call_args_list],
            [["-u", old["app"]], ["-f", self.base["app"]]],
        )
        current = RUN.inventory(self.local)
        current.pop("browser-registration.json")
        self.assertEqual(inventory, current)

    def test_generated_registration_scope(self):
        with patch.object(Path, "home", return_value=self.root):
            for path, development, expected in (
                ("other/.local/fixture/Aven.app", False, True),
                ("other/build/debug/Aven.rollback.app", True, True),
                ("other/build/Aven.app", False, False),
                ("Applications/Aven.app", True, False),
                ("other/.local/Unrelated.app", True, False),
                (".local/keychain-probe/AvenCryptoProbe.app", False, True),
            ):
                app = self.root / path
                contents = app / "Contents"
                contents.mkdir(parents=True)
                info = {
                    "CFBundleIdentifier": "dev.aven.browser",
                    "CFBundleExecutable": "AvenCryptoProbe" if "CryptoProbe" in path else "Aven",
                    "AvenDevelopmentBuild": development,
                }
                (contents / "Info.plist").write_bytes(plistlib.dumps(info))
                self.assertEqual(RUN.generated_browser(app), expected, path)
                info["CFBundleIdentifier"] = "org.example.other"
                (contents / "Info.plist").write_bytes(plistlib.dumps(info))
                self.assertFalse(RUN.generated_browser(app), path)

    def test_registration_rejects_stale_application_icon_owner_even_when_links_work(self):
        stale = {
            "preferred": str(self.root / "other/Aven.app"),
            "apps": [],
            "defaults": {"https": {"bundle": "dev.aven.browser", "app": self.base["app"]}},
        }
        with (
            patch.object(RUN, "processes", return_value=[123]),
            patch.object(RUN, "application_registration", return_value=stale),
            patch.object(RUN.subprocess, "run"),
            self.assertRaisesRegex(ValueError, "bundle identifier"),
        ):
            RUN.register_application(self.base)
        self.assertFalse((self.local / "browser-registration.json").exists())

    def test_registration_refuses_stopped_build_and_reports_stale_resolution(self):
        with (
            patch.object(RUN, "processes", return_value=[]),
            patch.object(RUN.subprocess, "run") as run,
            self.assertRaisesRegex(ValueError, "exact running personal build"),
        ):
            RUN.register_application(self.base)
        run.assert_not_called()
        stale = {
            "apps": [],
            "defaults": {"https": {"bundle": "dev.aven.browser", "app": str(self.root / "other/Aven.app")}},
        }
        with (
            patch.object(RUN, "processes", return_value=[123]),
            patch.object(RUN, "application_registration", return_value=stale),
            patch.object(RUN.subprocess, "run"),
            self.assertRaisesRegex(ValueError, "still routes https"),
        ):
            RUN.register_application(self.base)
        self.assertFalse((self.local / "browser-registration.json").exists())

    def test_changed_runtime_or_profile_inside_output_is_refused(self):
        changed = self.snapshot("b", "new")
        Path(changed["app"], "Contents/MacOS/Aven").write_text("modified")
        with self.assertRaisesRegex(ValueError, "runtime changed"):
            RUN.validate(changed)
        unsafe = dict(self.base, launch_profile=str(self.local / "c/out/profile"))
        with self.assertRaisesRegex(ValueError, "outside the generated runtime"):
            RUN.validate(unsafe)

    def test_build_failure_never_quits_or_changes_the_current_receipt(self):
        before = RUN.STATE.read_bytes()
        with (
            patch.object(RUN, "stage", side_effect=ValueError("build failed")),
            patch.object(RUN, "stop") as stop,
            self.assertRaisesRegex(ValueError, "build failed"),
        ):
            self.invoke("--build")
        stop.assert_not_called()
        self.assertEqual(RUN.STATE.read_bytes(), before)

    def test_playback_adapter_changes_invalidate_the_mac_ui(self):
        (self.root / "Package.swift").write_text("package")
        adapter = self.root / "platforms/ios/Sources/AvenWebKit/WebKitDriver.swift"
        adapter.parent.mkdir(parents=True)
        with patch.object(RUN.engine, "canvas_inputs", return_value={}):
            adapter.write_text("before")
            before = RUN.product_sources()
            adapter.write_text("after")
            self.assertNotEqual(before, RUN.product_sources())

    def test_staging_builds_then_reuses_only_source_matching_diagnostic_outputs(self):
        binary = self.local / "swift-bin"
        binary.mkdir()
        (binary / "libAvenUI.dylib").write_text("fresh UI")
        (binary / "CustosGuardian").write_text("fresh guardian")
        sources = {"Package.swift": "same"}
        base = dict(
            self.base,
            lock={},
            native_inputs="native",
            swift_configuration="release",
            diagnostic_receipt="trace.json",
            task_sources={"browser": sources, "sdk": {"core": "same"}},
        )
        calls = []

        def stage_vpn(app, *, binary):
            helper = app / "Contents/Helpers/aven-vpn"
            helper.parent.mkdir(parents=True, exist_ok=True)
            helper.write_text("fresh VPN")
            return helper

        def run(*arguments, **kwargs):
            calls.append(arguments)
            if arguments[0] == "cp":
                shutil.copytree(arguments[-2], arguments[-1])
            return str(binary) if "--show-bin-path" in arguments else ""

        with (
            patch.object(RUN.engine, "native_inputs", return_value="native"),
            patch.object(RUN.engine, "custos_inputs", return_value={"core": "same"}),
            patch.object(RUN.engine, "inputs", return_value="inputs"),
            patch.object(RUN, "product_sources", return_value=sources) as source_inputs,
            patch.object(RUN.engine, "build_custos"),
            patch.object(RUN.engine, "build_canvas") as build_canvas,
            patch.object(RUN.engine, "require_stopped"),
            patch.object(RUN.engine, "run", side_effect=run),
            patch.object(RUN.engine, "stage_swift_resources"),
            patch.object(RUN.vpn, "build", return_value=binary / "aven-vpn") as build_vpn,
            patch.object(RUN.vpn, "stage", side_effect=stage_vpn) as stage_helper,
            patch.object(RUN.engine, "stage_browser_branding", return_value=False),
            patch.object(RUN.engine, "signing_identity", return_value="identity"),
            patch.object(RUN.engine, "sign_code") as sign,
            patch.object(RUN.engine, "verify_signatures"),
            patch.object(RUN.engine, "designated_requirement", return_value="stable"),
        ):
            candidate = RUN.stage(base)
            ui = Path(candidate["app"]) / "Contents/Frameworks/AvenUI.dylib"
            helper = Path(candidate["app"]) / "Contents/Helpers/aven-vpn"
            build_canvas.assert_called_once_with()
            build_vpn.assert_called_once_with()
            stage_helper.assert_called_once_with(Path(candidate["app"]), binary=binary / "aven-vpn")
            self.assertEqual(helper.read_text(), "fresh VPN")
            self.assertIn(helper, sign.call_args.args[0])
            self.assertEqual(ui.read_text(), "old")
            self.assertIn("diagnostic_receipt", candidate)
            self.assertEqual(candidate["swift_configuration"], "release")
            self.assertTrue(
                all(args[args.index("--configuration") + 1] == "release" for args in calls if args[0] == "swift")
            )
            self.assertLess(
                next(i for i, args in enumerate(calls) if args[0] == "swift"),
                next(i for i, args in enumerate(calls) if args[0] == "cp"),
            )
            for field in ("lock", "native_inputs"):
                original = RUN.PENDING.read_text()
                stale = json.loads(original)
                stale[field] = "different"
                RUN.PENDING.write_text(json.dumps(stale))
                with self.assertRaisesRegex(ValueError, "Pending build baseline"):
                    RUN.stage(base)
                RUN.PENDING.write_text(original)
            base["swift_configuration"] = "debug"
            unoptimized = RUN.stage(base)
            self.assertEqual(ui.read_text(), "fresh UI")
            self.assertNotIn("diagnostic_receipt", unoptimized)
            source_inputs.return_value = {"Package.swift": "changed"}
            updated = RUN.stage(base)
            self.assertEqual(ui.read_text(), "fresh UI")
            self.assertNotIn("diagnostic_receipt", updated)
        self.assertEqual(Path(base["app"], "Contents/Frameworks/AvenUI.dylib").read_text(), "old")

    def test_missing_or_unmanaged_installation_never_falls_back_to_build_path(self):
        candidate = self.snapshot("b", "new")
        RUN.INSTALLED.unlink()
        with patch.object(RUN, "stop") as stop, patch.object(RUN, "application_control_binary") as control:
            with self.assertRaisesRegex(ValueError, "must link"):
                RUN.launch_bundle(self.base)
            RUN.INSTALLED.symlink_to(candidate["app"])
            with self.assertRaisesRegex(ValueError, "must link"):
                RUN.relaunch(self.base, candidate)
            self.assertEqual(RUN.INSTALLED.resolve(), Path(candidate["app"]))
            RUN.INSTALLED.unlink()
            RUN.INSTALLED.mkdir()
            with self.assertRaisesRegex(ValueError, "must link"):
                RUN.relaunch(self.base, candidate)
            self.assertFalse(RUN.INSTALLED.is_symlink())
            self.assertTrue(RUN.INSTALLED.is_dir())
        stop.assert_not_called()
        control.assert_not_called()

    def test_failed_private_space_check_preserves_working_browser_before_either_update(self):
        self.journal.side_effect = ValueError("journal unavailable")
        for slot in ("b", "c"):
            candidate = self.snapshot(slot, "new")
            self.journal.reset_mock()
            with (
                self.subTest(slot=slot),
                patch.object(RUN, "stage", return_value=candidate),
                patch.object(RUN, "stop") as stop,
                patch.object(RUN, "launch") as launch,
                self.assertRaisesRegex(ValueError, "journal unavailable"),
            ):
                self.invoke("--build")
            self.journal.assert_called_once_with(
                Path(candidate["app"]) / "Contents/Frameworks/AvenUI.dylib", RUN.engine.CUSTOS_ROOT
            )
            stop.assert_not_called()
            launch.assert_not_called()
            self.assertEqual(RUN.INSTALLED.resolve(), Path(self.base["app"]))
            self.assertEqual(json.loads(RUN.STATE.read_text()), self.base)
            self.assertEqual((self.local / "profile/user-data").read_text(), "preserve")
            RUN.validate(self.base)
            RUN.validate(candidate)

    def test_private_space_check_never_uses_an_active_or_changed_build(self):
        candidate = self.snapshot("b", "new")
        with patch.object(RUN, "stop") as stop:
            with self.assertRaisesRegex(ValueError, "separate"):
                RUN.relaunch(self.base, self.base)
            with patch.object(RUN, "processes", return_value=[123]), self.assertRaisesRegex(ValueError, "inactive"):
                RUN.relaunch(self.base, candidate)
            Path(candidate["app"], "Contents/Frameworks/AvenUI.dylib").write_text("changed")
            with self.assertRaisesRegex(ValueError, "changed"):
                RUN.relaunch(self.base, candidate)
        self.journal.assert_not_called()
        stop.assert_not_called()

    def test_installation_changed_during_quit_is_preserved(self):
        candidate = self.snapshot("b", "new")

        def replace_installation(_):
            RUN.INSTALLED.unlink()
            RUN.INSTALLED.write_text("unrelated")

        with (
            patch.object(RUN, "stop", side_effect=replace_installation),
            patch.object(RUN, "launch") as launch,
            self.assertRaisesRegex(ValueError, "must link"),
        ):
            RUN.relaunch(self.base, candidate)
        launch.assert_not_called()
        self.assertEqual(RUN.INSTALLED.read_text(), "unrelated")

    def test_failed_link_swap_reopens_original_installation(self):
        candidate = self.snapshot("b", "new")
        with (
            patch.object(RUN, "stop") as stop,
            patch.object(Path, "replace", side_effect=PermissionError),
            patch.object(RUN, "launch") as launch,
            self.assertRaises(PermissionError),
        ):
            RUN.relaunch(self.base, candidate)
        stop.assert_called_once_with(self.base)
        launch.assert_called_once_with(self.base)
        self.assertEqual(RUN.INSTALLED.resolve(), Path(self.base["app"]))

    def test_cancelled_quit_keeps_both_bundles_and_does_not_launch(self):
        candidate = self.snapshot("b", "new")
        with (
            patch.object(RUN, "stage", return_value=candidate),
            patch.object(RUN, "stop", side_effect=ValueError("quit not confirmed")),
            patch.object(RUN, "launch") as launch,
            self.assertRaisesRegex(ValueError, "quit not confirmed"),
        ):
            self.invoke("--build")
        launch.assert_not_called()
        self.assertEqual(json.loads(RUN.STATE.read_text())["app"], self.base["app"])
        self.assertTrue(Path(candidate["app"]).is_dir())
        self.assertEqual(RUN.INSTALLED.resolve(), Path(self.base["app"]))

    def test_failed_launch_stops_candidate_then_reopens_previous_build(self):
        candidate = self.snapshot("b", "new")

        def start(value):
            self.assertEqual(RUN.INSTALLED.resolve(), Path(value["app"]))
            if value == candidate:
                raise ValueError("start failed")
            return 321

        with (
            patch.object(RUN, "stage", return_value=candidate),
            patch.object(RUN, "stop") as stop,
            patch.object(RUN, "launch", side_effect=start) as launch,
            self.assertRaisesRegex(ValueError, "start failed"),
        ):
            self.invoke("--build")
        self.assertEqual(stop.call_args_list, [call(self.base), call(candidate)])
        self.assertEqual([args.args[0]["app"] for args in launch.call_args_list], [candidate["app"], self.base["app"]])
        self.assertEqual(json.loads(RUN.STATE.read_text())["app"], self.base["app"])

    def test_failed_startup_verification_restores_installed_link(self):
        candidate = self.snapshot("b", "new")

        def verify(pid):
            self.assertEqual(pid, 123)
            self.assertEqual(RUN.INSTALLED.resolve(), Path(candidate["app"]))
            raise ValueError("verification failed")

        with (
            patch.object(RUN, "stop"),
            patch.object(RUN, "launch", side_effect=[123, 321]) as launch,
            self.assertRaisesRegex(ValueError, "verification failed"),
        ):
            RUN.relaunch(self.base, candidate, verify=verify)
        self.assertEqual(RUN.INSTALLED.resolve(), Path(self.base["app"]))
        self.assertEqual(launch.call_args_list, [call(candidate), call(self.base)])

    def test_success_publishes_candidate_and_retains_previous_runtime_and_profile(self):
        candidate = self.snapshot("b", "new")
        RUN.PENDING.write_text("pending")
        with (
            patch.object(RUN, "stage", return_value=candidate),
            patch.object(RUN, "stop"),
            patch.object(RUN, "launch", return_value=123),
        ):
            self.assertEqual(self.invoke("--build"), 0)
        self.assertEqual(RUN.INSTALLED.resolve(), Path(candidate["app"]))
        self.assertEqual(json.loads(RUN.STATE.read_text())["app"], candidate["app"])
        self.assertEqual(json.loads(RUN.ROLLBACK.read_text())["app"], self.base["app"])
        self.assertEqual((self.local / "profile/user-data").read_text(), "preserve")
        self.assertTrue(Path(self.base["app"]).exists())
        self.assertFalse(RUN.PENDING.exists())

    @unittest.skipUnless(sys.platform == "darwin", "Uses macOS atomic directory exchange")
    def test_repeat_updates_keep_the_pinned_app_and_applications_link(self):
        # The first update migrates a legacy link. Future builds alternate between
        # the two spare slots, leaving both the Dock path and its file ID intact.
        with patch.object(RUN, "stop"), patch.object(RUN, "processes", return_value=[]):
            fixed = self.snapshot("b", "first")
            RUN.PENDING.write_text("pending")
            with patch.object(RUN, "stage", return_value=fixed), patch.object(RUN, "launch", return_value=12):
                self.assertEqual(self.invoke("--build"), 0)
            pinned = RUN.INSTALLED.resolve()
            identity = pinned.stat().st_ino
            link_identity = RUN.INSTALLED.lstat().st_ino
            (pinned.parent / ".DS_Store").write_bytes(b"Finder view")
            previous = "first"
            for index, slot in enumerate(("c", "a")):
                name = f"update-{index}"
                candidate = self.snapshot(slot, name)
                staged = Path(candidate["app"])
                (staged.parent / "engine.dylib").write_text(name)
                candidate["artifacts"] = RUN.engine.artifacts(staged)
                candidate["runtime_entries"] = RUN.inventory(staged.parent)
                RUN.PENDING.write_text(json.dumps(candidate))

                def start(value, expected=name):
                    RUN.validate(value)
                    self.assertEqual(Path(value["app"]), pinned)
                    self.assertEqual((pinned / "Contents/MacOS/Aven").read_text(), expected)
                    self.assertEqual((pinned.parent / "engine.dylib").read_text(), expected)
                    return 123

                with patch.object(RUN, "stage", return_value=candidate), patch.object(RUN, "launch", side_effect=start):
                    self.assertEqual(self.invoke("--build"), 0)
                self.assertEqual(RUN.INSTALLED.resolve(), pinned)
                self.assertEqual(pinned.stat().st_ino, identity)
                self.assertEqual(RUN.INSTALLED.lstat().st_ino, link_identity)
                self.assertEqual((pinned.parent / ".DS_Store").read_bytes(), b"Finder view")
                current = RUN.read_snapshot()
                rollback = json.loads(RUN.ROLLBACK.read_text())
                RUN.validate(rollback)
                self.assertEqual(Path(current["app"]), pinned)
                self.assertEqual(Path(rollback["app"]), staged)
                self.assertEqual((staged / "Contents/MacOS/Aven").read_text(), previous)
                self.assertEqual(current, json.loads((pinned.parent.parent / "macos-build.json").read_text()))
                previous = name

    @unittest.skipUnless(sys.platform == "darwin", "Uses macOS atomic directory exchange")
    def test_failed_update_restores_contents_at_same_dock_location(self):
        candidate = self.snapshot("c", "new")
        staged = Path(candidate["app"])
        (staged.parent / "new.dylib").write_text("new component")
        candidate["artifacts"] = RUN.engine.artifacts(staged)
        candidate["runtime_entries"] = RUN.inventory(staged.parent)
        pinned = RUN.INSTALLED.resolve()
        identity = pinned.stat().st_ino
        attempts = []

        def start(value):
            RUN.validate(value)
            self.assertEqual(Path(value["app"]), pinned)
            attempts.append((pinned / "Contents/MacOS/Aven").read_text())
            if len(attempts) == 1:
                raise ValueError("startup failed")
            return 123

        with (
            patch.object(RUN, "SLOTS", sorted(RUN.SLOTS)),
            patch.object(RUN, "stop"),
            patch.object(RUN, "processes", return_value=[]),
            patch.object(RUN, "launch", side_effect=start),
            self.assertRaisesRegex(ValueError, "startup failed"),
        ):
            RUN.relaunch(self.base, candidate)
        self.assertEqual(attempts, ["new", "old"])
        self.assertEqual(RUN.INSTALLED.resolve().stat().st_ino, identity)
        self.assertFalse((pinned.parent / "new.dylib").exists())
        RUN.validate(self.base)
        RUN.validate(candidate)

    def test_moving_to_rollback_refuses_unexpected_files_added_during_quit(self):
        candidate = self.snapshot("c", "new")
        extra = Path(self.base["app"]).parent / "do-not-move"

        def quit_browser(_):
            extra.write_text("preserve")

        with (
            patch.object(RUN, "stop", side_effect=quit_browser),
            patch.object(RUN, "processes", return_value=[]),
            patch.object(RUN, "launch") as launch,
            self.assertRaisesRegex(ValueError, "inventory changed"),
        ):
            RUN.relaunch(self.base, candidate)
        launch.assert_called_once_with(self.base)
        self.assertEqual(extra.read_text(), "preserve")
        RUN.validate(self.base)
        RUN.validate(candidate)

    def test_unknown_rollback_data_prevents_cleanup(self):
        previous = self.snapshot("c", "older")
        (self.local / "c/slot.json").write_text(json.dumps({"owner": "macos-aven-crypto"}))
        (Path(previous["app"]).parent / "user-file").write_text("preserve")
        with patch.object(RUN, "processes", return_value=[]), self.assertRaisesRegex(ValueError, "inventory changed"):
            RUN.retire(previous)
        self.assertTrue(Path(previous["app"]).is_dir())

    def test_cold_launch_uses_bundle_and_exact_saved_paths_without_a_monitor(self):
        pids = iter([[], [123]])
        control = self.local / "application-control"
        self.base["launch_workspace"] = str(self.local / "my workspace.json")
        with (
            patch.object(RUN, "application_control_binary", return_value=control),
            patch.object(RUN, "processes", side_effect=lambda app, children=False: [] if children else next(pids)),
            patch.object(RUN, "register_application"),
            patch.object(RUN.subprocess, "run", return_value=Mock(stdout="123\n")) as execute,
            patch.object(RUN.subprocess, "Popen") as spawn,
        ):
            self.assertEqual(RUN.launch(self.base), 123)
        spawn.assert_not_called()
        self.assertEqual(
            execute.call_args_list[0].args[0],
            [
                str(control),
                "launch",
                str(RUN.INSTALLED),
                self.base["app"],
                self.base["launch_workspace"],
                "--no-first-run",
                "--no-default-browser-check",
                "--no-startup-window",
                "--user-data-dir=" + self.base["launch_profile"],
                "about:blank",
            ],
        )
        execute.assert_called_with(
            [str(control), "activate", "123", self.base["app"] + "/Contents/MacOS/Aven"], check=True
        )

    def test_cold_launch_rejects_missing_or_ambiguous_browser_identity(self):
        for output, running in [("0", []), ("invalid", []), ("123", []), ("123", [456]), ("123", [123, 456])]:
            with (
                self.subTest(output=output, running=running),
                patch.object(RUN, "application_control_binary", return_value=self.local / "application-control"),
                patch.object(RUN.subprocess, "run", return_value=Mock(stdout=output)),
                patch.object(RUN, "processes", return_value=running),
                self.assertRaisesRegex(ValueError, "verify the launched"),
            ):
                RUN.launch_bundle(self.base)

    def test_diagnostic_filter_keeps_only_numeric_timings_without_opening_a_browser(self):
        timing = {"name": "sdk.test", "start": 1, "end": 2, "ms": 1000, "pid": 123}
        exit_event = {
            "name": "renderer.exit.status.2.code.9.visible.1.closing.0.locked.0",
            "start": 2000,
            "end": 2000,
            "ms": 0,
            "pid": 123,
        }
        stream = io.BytesIO(
            b"arbitrary browser log\nAVEN_PERF "
            + json.dumps(timing).encode()
            + b"\nAVEN_PERF "
            + json.dumps(exit_event).encode()
            + b"\n"
        )
        with patch.object(RUN.sys, "stdin", Mock(buffer=stream)), patch.object(RUN, "launch") as launch:
            self.assertEqual(self.invoke("--filter-timings"), 0)
            launch.assert_not_called()
        self.assertEqual(
            [json.loads(line) for line in (RUN.RUN / "performance.jsonl").read_text().splitlines()],
            [timing, exit_event],
        )
        for bad in (
            {**timing, "password": "discard"},
            {**timing, "ms": float("nan")},
            {**timing, "name": "https://example.test"},
        ):
            self.assertFalse(RUN.valid_timing(bad))

    def test_renderer_rejection_keeps_only_interface_and_numeric_metadata(self):
        prefix = b"[123:456:1202/003000:ERROR:mojo/interface_endpoint_client.cc:647] "
        with patch.object(RUN.time, "monotonic", return_value=2.5):
            event = RUN.renderer_rejection(prefix + b"Message 7 rejected by interface blink.mojom.WidgetHost\n")
        self.assertEqual(
            event,
            {
                "name": "renderer.ipc.reject.blink.mojom.WidgetHost.7",
                "start": 2500,
                "end": 2500,
                "ms": 0,
                "pid": 123,
            },
        )
        self.assertTrue(RUN.valid_timing(event))
        for line in (
            b"unrelated browser log\n",
            prefix + b"Message 7 rejected by interface https://example.test/private\n",
            prefix + b"Message 7 rejected by interface blink.mojom.WidgetHost extra page data\n",
        ):
            self.assertIsNone(RUN.renderer_rejection(line))


if __name__ == "__main__":
    unittest.main()
