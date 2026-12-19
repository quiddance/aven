"""Keep Mac launch/profile identity and development replacement failure paths safe."""

import importlib.util
import io
import json
import plistlib
import shutil
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import Mock, call, patch

TOOLS = Path(__file__).parents[1]
sys.path.insert(0, str(TOOLS))
SPEC = importlib.util.spec_from_file_location("macos_run", TOOLS / "macos_run.py")
RUN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUN)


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
            "RUN": self.local / "macos-run",
            "STATE": self.local / "current.json",
            "ROLLBACK": self.local / "rollback.json",
            "PENDING": self.local / "pending.json",
            "SLOTS": [self.local / name for name in ("a", "b", "c")],
        }.items():
            change = patch.object(RUN, key, value)
            change.start()
            self.addCleanup(change.stop)
        RUN.RUN.mkdir()
        self.base = self.snapshot("a", "old")
        RUN.STATE.write_text(json.dumps(self.base))
        (self.local / "profile").mkdir()
        (self.local / "profile/user-data").write_text("preserve")

    def snapshot(self, slot, content):
        app = self.local / slot / "out/Aven.app"
        for name in ("Contents/MacOS/Aven", "Contents/Frameworks/AvenUI.dylib", "Contents/Helpers/CustosGuardian"):
            path = app / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"AvenDevelopmentBuild": True}))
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
            base["swift_configuration"] = "debug"
            unoptimized = RUN.stage(base)
            self.assertEqual(ui.read_text(), "fresh UI")
            self.assertNotIn("diagnostic_receipt", unoptimized)
            source_inputs.return_value = {"Package.swift": "changed"}
            updated = RUN.stage(base)
            self.assertEqual(ui.read_text(), "fresh UI")
            self.assertNotIn("diagnostic_receipt", updated)
        self.assertEqual(Path(base["app"], "Contents/Frameworks/AvenUI.dylib").read_text(), "old")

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

    def test_failed_launch_stops_candidate_then_reopens_previous_build(self):
        candidate = self.snapshot("b", "new")
        with (
            patch.object(RUN, "stage", return_value=candidate),
            patch.object(RUN, "stop") as stop,
            patch.object(RUN, "launch", side_effect=[ValueError("start failed"), 321]) as launch,
            self.assertRaisesRegex(ValueError, "start failed"),
        ):
            self.invoke("--build")
        self.assertEqual(stop.call_args_list, [call(self.base), call(candidate)])
        self.assertEqual([args.args[0]["app"] for args in launch.call_args_list], [candidate["app"], self.base["app"]])
        self.assertEqual(json.loads(RUN.STATE.read_text())["app"], self.base["app"])

    def test_success_publishes_candidate_and_retains_previous_runtime_and_profile(self):
        candidate = self.snapshot("b", "new")
        RUN.PENDING.write_text("pending")
        with (
            patch.object(RUN, "stage", return_value=candidate),
            patch.object(RUN, "stop"),
            patch.object(RUN, "launch", return_value=123),
        ):
            self.assertEqual(self.invoke("--build"), 0)
        self.assertEqual(json.loads(RUN.STATE.read_text())["app"], candidate["app"])
        self.assertEqual(json.loads(RUN.ROLLBACK.read_text())["app"], self.base["app"])
        self.assertEqual((self.local / "profile/user-data").read_text(), "preserve")
        self.assertTrue(Path(self.base["app"]).exists())
        self.assertFalse(RUN.PENDING.exists())

    def test_unknown_rollback_data_prevents_cleanup(self):
        previous = self.snapshot("c", "older")
        (self.local / "c/slot.json").write_text(json.dumps({"owner": "macos-aven-crypto"}))
        (Path(previous["app"]).parent / "user-file").write_text("preserve")
        with patch.object(RUN, "processes", return_value=[]), self.assertRaisesRegex(ValueError, "inventory changed"):
            RUN.retire(previous)
        self.assertTrue(Path(previous["app"]).is_dir())

    def test_monitor_uses_exact_profile_flags_and_keeps_only_numeric_timings(self):
        (self.local / "widevine-development.enabled").touch()
        self.base["launch_arguments"] = ["--aven-enable-widevine"]
        timing = {"name": "sdk.test", "start": 1, "end": 2, "ms": 1000, "pid": 123}
        exit_event = {
            "name": "renderer.exit.status.2.code.9.visible.1.closing.0.locked.0",
            "start": 2000,
            "end": 2000,
            "ms": 0,
            "pid": 123,
        }
        process = Mock(
            pid=123,
            stdout=io.BytesIO(
                b"arbitrary browser log\nAVEN_PERF "
                + json.dumps(timing).encode()
                + b"\nAVEN_PERF "
                + json.dumps(exit_event).encode()
                + b"\n"
            ),
        )
        process.wait.return_value = 0
        with patch.object(RUN.subprocess, "Popen", return_value=process) as spawn, redirect_stdout(io.StringIO()):
            self.assertEqual(RUN.monitor(self.base), 0)
        arguments = spawn.call_args.args[0]
        self.assertNotIn("--aven-enable-widevine", arguments)
        self.assertIn("--no-startup-window", arguments)
        self.assertIn("--user-data-dir=" + self.base["launch_profile"], arguments)
        self.assertEqual(spawn.call_args.kwargs["env"]["AVEN_WORKSPACE_PATH"], self.base["launch_workspace"])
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
