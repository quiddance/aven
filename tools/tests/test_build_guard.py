"""Check the installed dispatch path without editing any user configuration."""

import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_guard as guard
import build_sessions as sessions
import check_build_policy as policy
import chromium_host as host
import install_build_guard as install

from tools.tests.chromium_fixture import PIN

ROOT = sessions.ROOT


def git(root, *args):
    return subprocess.check_output(["git", "-C", root, *args], text=True).strip()


def commit(root):
    git(root, "init", "-q")
    git(root, "add", ".")
    git(root, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "pin", "--no-gpg-sign")
    return git(root, "rev-parse", "HEAD")


class BuildGuardTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.root = self.base / "aven"
        self.other = self.base / "older checkout"
        self.home = self.base / "local tools"
        self.sources = {}
        for platform in ("linux", "windows"):
            src = self.root / f".local/aven-{platform}-cross/159/src"
            src.mkdir(parents=True)
            (src / "source").touch()
            self.sources[platform] = src
        head = commit(self.sources["linux"])
        shutil.copytree(self.sources["linux"] / ".git", self.sources["windows"] / ".git")
        (self.root / ".gitignore").write_text(".local/\n")
        self.pin = dict(PIN, commit=head)
        (self.root / host.PIN).parent.mkdir(parents=True)
        (self.root / host.PIN).write_text(json.dumps(self.pin))
        (self.root / "tools").mkdir()
        shutil.copy(ROOT / "tools/build_guard.zsh", self.root / "tools")
        for file in install.FILES:
            shutil.copy(ROOT / f"tools/{file}.py", self.root / "tools")
        for group in guard.ADAPTERS.values():
            for name in group:
                (self.root / name).parent.mkdir(exist_ok=True)
                shutil.copy(ROOT / name, self.root / name)
        self.revision = commit(self.root)
        git(self.root, "update-ref", host.MAIN, self.revision)
        git(self.root, "worktree", "add", "-q", "--detach", self.other)
        self.store = sessions.storage(self.root)

    def test_scheduled_refresh_runs_only_the_installed_guard(self):
        install.stage(self.root, self.home, self.revision)
        driver = self.home / "tools/refresh_chromium.py"
        (self.root / "tools/refresh_chromium.py").unlink()
        args = [sys.executable, "-I", "-B", "-S", str(driver)]
        plist = plistlib.loads(subprocess.check_output([*args, "--plist"], cwd=self.other))
        self.assertTrue(Path(plist["ProgramArguments"][0]).samefile(sys.executable))
        self.assertEqual(plist["ProgramArguments"][1:], args[1:])
        result = subprocess.run(plist["ProgramArguments"], cwd=self.other, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("remote failed", result.stderr)

    def test_scope_includes_subdirectories_and_explicit_packages(self):
        for args in (["--manifest-path", str(self.other / "Cargo.toml")], [f"--package-path={self.other}"]):
            self.assertEqual(guard.checkout(self.root, self.base, args), self.other)
        self.assertEqual(guard.checkout(self.root, self.sources["linux"], []), self.root)
        self.assertIsNone(guard.checkout(self.root, self.base, []))
        with self.assertRaisesRegex(ValueError, "one Aven"):
            guard.checkout(self.root, self.other, ["--manifest-path", str(self.root / "Cargo.toml")])

    def test_cross_platform_lease_precedes_mutation_and_stops_on_interrupt(self):
        for platform, src in self.sources.items():
            with host.cross(self.other, platform, "arm64", src):
                record = sessions.read_record(self.store / host.PENDING)
                self.assertIn(platform, record["action"])
                with self.assertRaisesRegex(ValueError, "owns"), host.operation(self.root, self.pin, explicit=False):
                    self.fail()
                with self.assertRaisesRegex(ValueError, "owns"), host.cross(self.root, "windows", "arm64"):
                    self.fail()
            self.assertFalse((self.store / host.PENDING).exists())
        with self.assertRaises(KeyboardInterrupt), host.cross(self.root, "linux", "arm64"):
            raise KeyboardInterrupt
        with self.assertRaisesRegex(ValueError, "interrupted"), host.cross(self.other, "windows", "arm64"):
            self.fail()

    def test_cross_uses_reviewed_pin_and_rejects_other_tree_or_redirected_output(self):
        with self.assertRaisesRegex(ValueError, "registered"), host.cross(self.root, "linux", "arm64", self.other):
            self.fail()
        (self.other / host.PIN).write_text(json.dumps(dict(self.pin, version="158.0.1.1")))
        with host.cross(self.other, "linux", "arm64") as pin:
            self.assertEqual(pin, self.pin)
        with self.assertRaisesRegex(ValueError, "Requalify"), host.cross(self.other, "linux", "arm64", qualified={}):
            self.fail()
        (self.sources["linux"] / "out").symlink_to(self.base)
        with self.assertRaisesRegex(ValueError, "Unsafe"), host.cross(self.root, "linux", "arm64"):
            self.fail()
        self.assertFalse((self.store / host.PENDING).exists())

    def test_guard_checks_incremental_mac_runtime_including_accepted_fallback(self):
        path = self.root / ".local/accepted.json"
        sessions.write_record(path, {"lock": self.pin})
        with self.assertRaisesRegex(ValueError, "Stale"):
            guard.dispatch(self.root, self.root, "make", ["macos-build"])
        shutil.copy(ROOT / "tools/macos_run.py", self.root / "tools")
        self.assertIsNone(guard.dispatch(self.root, self.root, "make", ["macos-build"]))
        sessions.write_record(self.root / ".local/macos-arm64-build.json", {"lock": dict(self.pin, version="1.2.3.4")})
        with self.assertRaisesRegex(ValueError, "runtime is stale"):
            guard.dispatch(self.root, self.root, "make", ["macos-build"])

    def test_depot_tools_only_update_requires_new_clean_launchers(self):
        tools = self.root / ".local/depot_tools"
        tools.mkdir()
        for name in ("autoninja", "gn"):
            path = tools / name
            path.write_text("#!/bin/sh\nexit 0\n")
            path.chmod(0o700)
        pin = dict(self.pin, depot_tools_commit=commit(tools))
        self.assertEqual(host.desktop_tools(self.other, pin), tools)
        with (
            self.assertRaisesRegex(ValueError, "depot_tools"),
            host.cross(self.other, "windows", "arm64", compile_desktop=True),
        ):
            self.fail()
        (tools / "gn").write_text("changed")
        with self.assertRaisesRegex(ValueError, "depot_tools"):
            host.desktop_tools(self.other, pin)

    def test_desktop_public_stage_and_full_build_hold_the_lease(self):
        import windows_custos

        from platforms.desktop import build

        (self.other / host.PIN).write_text("unfinished change")
        src = self.sources["windows"]
        output = Path("out/aven-win-arm64")
        args = src / output / "args.gn"
        args.parent.mkdir(parents=True)
        tuned = (ROOT / "platforms/windows/args.gn").read_bytes() + b"\n# local SDK\n"
        args.write_bytes(tuned)
        pending = self.store / host.PENDING

        def verify(*command, **kwargs):
            self.assertTrue(pending.is_file())
            self.assertEqual(args.read_bytes(), tuned)
            return output

        argv = ["build.py", str(src), "windows", "--preserve-gn-args", "--custos-sdk", "test"]
        with (
            patch.object(build, "PLATFORMS", self.other / "platforms"),
            patch.object(sys, "argv", argv),
            patch.object(windows_custos, "validate"),
            patch.object(windows_custos, "stage", side_effect=verify),
            patch.object(build, "_stage", side_effect=verify) as stage,
            patch.object(host, "desktop_tools", return_value=self.base),
            patch.object(shutil, "which", side_effect=lambda tool: tool),
            patch.object(build, "run", side_effect=verify) as run,
        ):
            build.stage(src, "windows", "arm64", preserve_gn_args=True)
            self.assertFalse(pending.exists())
            build.main()
            self.assertTrue(stage.call_args.kwargs["preserve_gn_args"])
            self.assertEqual(stage.call_args.kwargs["pin"], self.pin)
            self.assertEqual([call.args[0] for call in run.call_args_list], ["gn", "autoninja"])
        self.assertFalse(pending.exists())
        self.assertEqual(args.read_bytes(), tuned)
        os.link(args, self.base / "linked.gn")
        with self.assertRaisesRegex(ValueError, "no links"):
            build._stage(src, "windows", "arm64", preserve_gn_args=True)

    def test_linux_pin_change_blocks_promotion_after_host_build(self):
        import linux_run

        def advance():
            (self.root / host.PIN).write_text(json.dumps(dict(self.pin, version="160.0.1.2")))
            git(self.root, "update-ref", host.MAIN, commit(self.root))
            return self.root / ".local/linux-cross/runtime-staging"

        with (
            patch.object(linux_run, "ROOT", self.root),
            patch.object(linux_run.platform, "system", return_value="Darwin"),
            patch.object(linux_run, "build_on_host", side_effect=advance),
            patch.object(linux_run, "run") as guest,
            self.assertRaisesRegex(ValueError, "pin changed"),
        ):
            linux_run.main(["--build"])
        guest.assert_not_called()

    def test_direct_call_keeps_package_cwd_and_refuses_output_overrides(self):
        (self.root / "tools/linux_run.py").unlink()
        cwd = self.other / "tools"
        with patch.object(sessions, "run", return_value=8) as run:
            self.assertEqual(guard.dispatch(self.other, cwd, "cargo", ["test", "--offline"]), 8)
            run.assert_called_once_with(self.other, "cargo test", ["cargo", "test", "--offline"], cwd=cwd)
        for tool, args in [
            ("cargo", ["build", "--config=bad"]),
            ("cargo", ["test", "--build-dir", "other"]),
            ("cargo", ["test", "--target-dir=other"]),
            ("cargo", ["rustc"]),
            ("swift-test", ["--scratch-path=/tmp/other"]),
            ("swift", ["build", "@response"]),
            ("xcrun", ["swift", "build", "--build-path", "/tmp/bypass"]),
            ("ninja", []),
            ("autoninja", ["-C", "out"]),
            ("gclient", ["sync"]),
            ("make", ["linux-build"]),
        ]:
            with self.subTest(tool=tool, args=args), self.assertRaises(ValueError):
                guard.dispatch(self.root, self.root, tool, args)
        with patch.object(sys, "platform", "darwin"), self.assertRaises(ValueError):
            guard.dispatch(self.root, self.root, "swift", ["test", "--", "--filter", "x"])

    def test_hook_denies_explicit_paths_in_aven_only(self):
        event = dict(tool_name="Bash", cwd=str(self.other))
        for command in ("command /usr/bin/swift test", "env ~/.cargo/bin/cargo build", "python3 build-host.py"):
            with self.assertRaises(ValueError):
                guard.hook(self.root, dict(event, tool_input=dict(command=command)))
        guard.hook(self.root, dict(event, tool_input=dict(command="cargo test --offline")))
        guard.hook(self.root, dict(event, cwd=str(self.base), tool_input=dict(command="/usr/bin/swift build")))

    def test_hook_checks_real_script_and_package_location(self):
        script = self.other / "platforms/desktop/build.py"
        script.parent.mkdir(parents=True)
        script.touch()
        for cwd, command in [
            (self.root, f'python3 "{script}"'),
            (self.base, f'python3 "{script}"'),
            (script.parent, "python3 build.py"),
            (self.base, f'cargo test --manifest-path "{self.other}/Cargo.toml"'),
            (self.base, f'swift build --package-path "{self.other}"'),
        ]:
            with self.subTest(command=command), self.assertRaises(ValueError):
                guard.hook(self.root, dict(tool_name="Bash", cwd=str(cwd), tool_input=dict(command=command)))

    def test_installed_adapter_refuses_legacy_suites_before_launch(self):
        install.stage(self.root, self.home, self.revision)
        for suite, names in guard.ADAPTERS.items():
            path = self.other / names[0]
            path.write_text("touch escaped" if path.suffix == ".sh" else "open('escaped', 'w').close()")
            result = subprocess.run(
                [self.home / "bin/aven-build", "test", "--suite", suite],
                cwd=self.other,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertIn("Stale or changed", result.stderr)
            self.assertFalse((self.other / "escaped").exists())

    def test_installed_pin_follows_new_main_even_without_checkout_tools(self):
        install.stage(self.root, self.home, self.revision)
        shutil.rmtree(self.other / "tools")
        path = self.other / host.PIN
        path.write_text("dirty")
        new = dict(self.pin, version="160.0.0.1", commit="a" * 40)
        for pin in [self.pin, new]:
            if pin == new:
                (self.root / host.PIN).write_text(json.dumps(new))
                git(self.root, "update-ref", host.MAIN, commit(self.root))
            for tool in ["aven-build", "make"]:
                result = subprocess.check_output([self.home / "bin" / tool, "chromium-pin"], cwd=self.other)
                self.assertEqual(json.loads(result), pin)
                self.assertEqual(path.read_text(), "dirty")

    def test_legacy_adapter_needs_lease_and_receives_only_temporary_pin(self):
        install.stage(self.root, self.home, self.revision)
        adapter = self.other / "tools/engine.py"
        path = self.other / host.PIN
        path.write_text("dirty")
        command = [self.home / "bin/make", "build"]
        adapter.write_text("raise AssertionError")
        result = subprocess.run(command, cwd=self.other, capture_output=True, text=True, check=False)
        self.assertIn("predates managed", result.stderr)
        adapter.write_text(
            "# fixture: chromium_host.operation( and read_lock(args.lock or path)\n"
            "import sys,pathlib\n"
            "assert sys.argv[1:3] == ['build','--lock']\n"
            "snapshot=pathlib.Path(sys.argv[3]); print(snapshot);print(snapshot.read_text())\n"
        )
        result = subprocess.run(command, cwd=self.other, capture_output=True, text=True, check=False)
        self.assertIn("Unqualified legacy producer", result.stderr)
        self.assertFalse(result.stdout)
        with adapter.open("a") as f:
            f.write("pathlib.Path('evidence').write_text(str(snapshot)+'\\n'+snapshot.read_text());sys.exit(1)\n")
        hashes = {name: hashlib.sha256((self.other / "tools" / name).read_bytes()).hexdigest() for name in guard.LEGACY}
        with patch.dict(guard.LEGACY, hashes), self.assertRaises(subprocess.CalledProcessError):
            guard.managed_engine(self.other, "build")
        name, data = (self.other / "evidence").read_text().splitlines()
        self.assertEqual(json.loads(data), self.pin)
        self.assertFalse(Path(name).exists())
        self.assertEqual(path.read_text(), "dirty")

    def test_installed_snapshot_works_in_stale_worktree_and_preserves_unrelated_tools(self):
        install.stage(self.root, self.home, self.revision)
        with self.assertRaises(ValueError):
            install.stage(self.root, self.home, self.revision)
        config = json.loads((self.home / "hooks.json").read_text())
        (entry,) = config["hooks"]["PreToolUse"]
        self.assertEqual(entry["matcher"], "Bash")
        (command,) = entry["hooks"]
        event = dict(tool_name="Bash", cwd=str(self.other), tool_input=dict(command="/usr/bin/swift test"))
        decision = subprocess.check_output(["sh", "-c", command["command"]], input=json.dumps(event), text=True)
        self.assertEqual(json.loads(decision)["hookSpecificOutput"]["permissionDecision"], "deny")
        event["cwd"] = str(self.base)
        self.assertEqual(
            subprocess.check_output(["sh", "-c", command["command"]], input=json.dumps(event), text=True), ""
        )
        shutil.rmtree(self.other / "tools")
        tool = self.base / "cargo"
        tool.write_text('#!/bin/sh\nprintf "%s" "$1"\n')
        tool.chmod(0o700)
        env = dict(os.environ, PATH=f"{self.home}/bin:{self.base}:{os.environ['PATH']}")
        for folder, arg in ((self.base, "build"), (self.other, "--version")):
            result = subprocess.check_output(["cargo", arg], cwd=folder, env=env, text=True)
            self.assertEqual(result, arg)
        result = subprocess.run(
            ["cargo", "check", "--message-format=json"],
            cwd=self.other,
            env=env,
            text=True,
            capture_output=True,
            check=True,
        )
        self.assertEqual(result.stdout, "check")
        self.assertIn("Retired", result.stderr)
        status = subprocess.check_output(["make", "build-status"], cwd=self.other, env=env, text=True)
        self.assertIn(self.pin["commit"], status)
        rejected = subprocess.run(["cargo", "clean"], cwd=self.other, env=env, capture_output=True, check=False)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertFalse((self.other / ".local").exists())

    @unittest.skipUnless(shutil.which("zsh"), "requires zsh")
    def test_shell_enters_and_leaves_linked_checkout(self):
        home = self.base / "home"
        destination = home / ".local/share/aven-build-guard"
        install.stage(self.root, destination, self.revision)
        relative = self.base / "relative"
        git(self.root, "worktree", "add", "-q", "--detach", relative)
        entry = relative / ".git"
        link = entry.read_text().strip().removeprefix("gitdir: ")
        entry.write_text("gitdir: " + os.path.relpath(link, relative) + "\n")
        path = subprocess.check_output(
            [
                "zsh",
                "-f",
                "-c",
                'source "$1"; source "$1"; cd "$2"; print -r -- "$PATH"; cd "$3"; print -r -- "$PATH"; cd "$4"; print -r -- "$PATH"',
                "zsh",
                destination / "tools/build_guard.zsh",
                self.other,
                relative,
                self.base,
            ],
            env=dict(os.environ, HOME=str(home)),
            cwd=self.base,
            text=True,
        ).splitlines()
        self.assertEqual(path[0].split(":").count(str(destination / "bin")), 1)
        self.assertEqual(path[0].split(":")[0], str(destination / "bin"))
        self.assertEqual(path[1], path[0])
        self.assertNotIn(str(destination / "bin"), path[2].split(":"))

    def test_frozen_linux_adapter_uses_its_qualified_source_and_the_common_lease(self):
        folder = self.root / ".local/linux-cross"
        folder.mkdir()
        adapter = self.root / "tools/linux_run.py"
        adapter.write_text(
            "from pathlib import Path\nassert Path('.local/build-sessions/chromium-pending.json').is_file()"
        )
        receipt = dict(
            qualified=True,
            source=str(self.other),
            chromium=self.pin,
            baseline={"tools/linux_run.py": hashlib.sha256(adapter.read_bytes()).hexdigest()},
        )
        (folder / "preview-qualification.json").write_text(json.dumps(receipt))
        with patch.object(guard, "start_preview_driver") as start:
            self.assertEqual(guard.dispatch(self.root, self.root, "make", ["linux-build"]), 0)
            start.assert_called_once_with(self.root)
        adapter.write_text("raise AssertionError")
        with self.assertRaisesRegex(ValueError, "Requalify"):
            guard.dispatch(self.root, self.root, "make", ["linux-build"])

        receipt["baseline"]["tools/linux_run.py"] = hashlib.sha256(adapter.read_bytes()).hexdigest()
        (folder / "preview-qualification.json").write_text(json.dumps(receipt))
        with self.assertRaises(subprocess.CalledProcessError), host.cross(self.other, "linux", "arm64"):
            raise subprocess.CalledProcessError(1, ["builder"])
        with (
            self.assertRaisesRegex(ValueError, "producer retirement"),
            host.operation(self.root, self.pin, explicit=False),
        ):
            self.fail()
        (self.other / host.PIN).write_text(json.dumps(dict(self.pin, version="158.0.1.1")))
        with self.assertRaisesRegex(ValueError, "qualified Linux"):
            host.preview_source(self.root, receipt)

    def test_ci_finds_unregistered_local_builders(self):
        (self.root / "unmanaged.sh").write_text(
            "cargo test --locked\nswift build\nninja -C out chrome\ngn gen out/test\n"
        )
        (self.root / "compile.py").write_text('run("/bin/cargo", "check")\nrun(["gn", "gen"])\n')
        git(self.root, "add", "unmanaged.sh", "compile.py")
        with patch.object(policy, "ROOT", self.root):
            files = dict(policy.inventory())
            self.assertEqual(files["unmanaged.sh"], 4)
            self.assertEqual(files["compile.py"], 2)
            self.assertEqual(policy.main(), 1)

    def test_scratch_variable_is_not_a_lease(self):
        with patch.dict(os.environ, AVEN_BUILD_SCRATCH=str(self.base)), self.assertRaises(FileNotFoundError):
            sessions.current(self.root)


if __name__ == "__main__":
    unittest.main()
