import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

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
            checks.check_swift(Path("swift"))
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
            checks.check_rust("platforms/desktop/desktop-view", Path("cargo"))
        commands = [call.args for call in run.call_args_list]
        self.assertEqual([cmd[1] for cmd in commands], ["test", "check", "test", "check"])
        for index, cmd in enumerate(commands):
            self.assertIn("--offline", cmd)
            self.assertIn("--locked", cmd)
            self.assertEqual("--all-features" in cmd, index >= 2)
            self.assertEqual(checks.WINDOWS in cmd, cmd[1] == "check")

    def test_component_runner_requires_managed_scratch(self):
        with (
            patch.object(checks.build_sessions, "current", return_value=None),
            patch.object(checks, "run") as run,
            patch.object(sys, "argv", ["check"]),
            self.assertRaisesRegex(SystemExit, "make build-test SUITE=desktop"),
        ):
            checks.main()
        run.assert_not_called()

    def test_wrong_or_dirty_checkout_cannot_start_suites(self):
        with tempfile.TemporaryDirectory() as temporary:
            parent = Path(temporary)
            for name in ["aven", "eidos", "custos"]:
                (parent / name).mkdir()
            with (
                patch.object(checks, "ROOT", parent / "aven"),
                patch.object(checks.build_sessions, "current", return_value=parent / "scratch"),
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

    def test_toolbar_executes_the_explicit_host_build(self):
        for host in ("aarch64-apple-darwin", "x86_64-apple-darwin"):
            with (
                patch.object(checks, "run", return_value=f"rustc\nhost: {host}\n") as run,
                patch.object(checks, "exchange") as exchange,
            ):
                checks.check_toolbar(Path("swift"), Path("cargo"))
            args = run.call_args.args
            self.assertEqual(args[args.index("--target") + 1], host)
            self.assertEqual(exchange.call_count, 2)
            for call in exchange.call_args_list:
                self.assertEqual(call.args[1], Path("cargo") / host / "debug/examples/round_trip")
        with self.assertRaises(ValueError):
            checks.host_target("host: aarch64-pc-windows-msvc")

    def test_settings_runs_both_hosts_in_one_synthetic_exchange(self):
        host = "aarch64-apple-darwin"
        with (
            patch.object(checks, "run", return_value=f"rustc\nhost: {host}\n") as run,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_settings(Path("swift"), Path("cargo"))
        self.assertIn("tools/eidos-settings-check/main.swift", run.call_args_list[0].args)
        self.assertIn("search_exchange", run.call_args.args)
        exchange.assert_called_once_with(
            Path("swift/settings-check"), Path("cargo") / host / "debug/examples/search_exchange"
        )

    def test_find_pairs_the_window_owner_and_combined_root(self):
        with (
            patch.object(checks, "build_peers", return_value=("owner", "root")) as build,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_find(Path("swift"), Path("cargo"))
        build.assert_called_once_with(
            Path("swift"),
            Path("cargo"),
            "desktop",
            "find_exchange",
            "core/Tests/AvenCoreDesktopBridgeTests/ToolbarFixture.swift",
        )
        exchange.assert_called_once_with("owner", "root")

    def test_sidebar_pairs_scoped_owner_and_retained_controls(self):
        with (
            patch.object(checks, "build_peers", return_value=("owner", "view")) as build,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_sidebar(Path("swift"), Path("cargo"))
        build.assert_called_once_with(Path("swift"), Path("cargo"), "sidebar", "sidebar_exchange")
        exchange.assert_called_once_with("owner", "view")

    def test_switcher_exercises_both_owners_with_one_view(self):
        with (
            patch.object(checks, "build_peers", return_value=("owner", "view")) as build,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_switcher(Path("swift"), Path("cargo"))
        build.assert_called_once_with(
            Path("swift"), Path("cargo"), "settings", "switcher_exchange", owner_name="switcher"
        )
        self.assertEqual(exchange.call_count, 2)
        self.assertEqual(exchange.call_args_list[0].args, ("owner", "view"))
        exchange.assert_called_with("owner", "view", owner_flags=("--windows",))

    def test_recent_pairs_both_owners_with_the_same_list(self):
        with (
            patch.object(checks, "build_peers", return_value=("owner", "view")) as build,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_recent(Path("swift"), Path("cargo"))
        build.assert_called_once_with(
            Path("swift"), Path("cargo"), "desktop", "switcher_rows_exchange", owner_name="recent"
        )
        self.assertEqual(exchange.call_count, 2)
        self.assertEqual(exchange.call_args_list[0].args, ("owner", "view"))
        exchange.assert_called_with("owner", "view", owner_flags=("--windows",))

    def test_toast_checks_both_layouts_against_one_owner(self):
        with (
            patch.object(checks, "build_peers", return_value=("owner", "view")) as build,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_toast(Path("swift"), Path("cargo"))
        build.assert_called_once_with(
            Path("swift"),
            Path("cargo"),
            "desktop",
            "toast_exchange",
            "core/Tests/AvenCoreDesktopBridgeTests/ToolbarFixture.swift",
            owner_name="toast",
        )
        self.assertEqual(exchange.call_count, 2)
        exchange.assert_any_call("owner", "view")
        exchange.assert_called_with("owner", "view", "--windows")

    def test_downloads_bind_the_same_host_to_hover_and_compact_rows(self):
        with (
            patch.object(checks, "build_peers", return_value=("owner", "view")) as build,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_downloads(Path("swift"), Path("cargo"))
        build.assert_called_once_with(Path("swift"), Path("cargo"), "download", "recent_downloads_exchange")
        self.assertEqual(exchange.call_count, 2)
        exchange.assert_any_call("owner", "view")
        exchange.assert_called_with("owner", "view", "--windows", owner_flags=("--windows",))

    def test_startup_receives_native_availability_on_both_sides(self):
        with (
            patch.object(checks, "build_peers", return_value=("owner", "view")) as build,
            patch.object(checks, "exchange") as exchange,
        ):
            checks.check_startup(Path("swift"), Path("cargo"))
        build.assert_called_once_with(
            Path("swift"), Path("cargo"), "settings", "startup_exchange", owner_name="startup"
        )
        self.assertEqual(exchange.call_count, 2)
        exchange.assert_any_call("owner", "view")
        exchange.assert_called_with("owner", "view", "--windows", owner_flags=("--windows",))

    def test_toolbar_requires_both_successful_peers(self):
        for owner_status, peer_status in [(1, 0), (0, 1)]:
            owner, peer = MagicMock(), MagicMock()
            owner.__enter__.return_value = owner
            peer.__enter__.return_value = peer
            owner.wait.return_value = owner_status
            peer.wait.return_value = peer_status
            with patch.object(subprocess, "Popen", side_effect=[owner, peer]), self.assertRaises(ValueError):
                checks.exchange("owner", "view")
            owner.stdout.close.assert_called_once()
            owner.stdin.close.assert_called_once()

    def test_toolbar_timeout_retires_only_its_children(self):
        owner, peer = MagicMock(), MagicMock()
        owner.__enter__.return_value = owner
        peer.__enter__.return_value = peer
        owner.poll.return_value = peer.poll.return_value = None
        peer.wait.side_effect = subprocess.TimeoutExpired("view", 10)
        with (
            patch.object(subprocess, "Popen", side_effect=[owner, peer]),
            self.assertRaises(subprocess.TimeoutExpired),
        ):
            checks.exchange("owner", "view", "--windows")
        peer.wait.assert_called_once_with(timeout=10)
        peer.kill.assert_called_once()
        owner.kill.assert_called_once()

    def test_wrong_sdk_and_process_failure_are_fatal(self):
        with patch.dict(checks.os.environ, {"AVEN_FOLIO_SDK": "/other"}), self.assertRaises(ValueError):
            checks.verify_inputs(Path("swift"), Path("cargo"))
        result = subprocess.CompletedProcess([], 1, stdout="test result: ok. 1 passed; 0 failed;")
        with patch.object(subprocess, "run", return_value=result), self.assertRaises(subprocess.CalledProcessError):
            checks.run("cargo", "test")
