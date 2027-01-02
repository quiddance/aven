"""Check the installed dispatch path without editing any user configuration."""

import hashlib
import json
import os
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
        self.pin = dict(host.engine.read_lock(ROOT / host.PIN), version="159.0.1.9", commit=head)
        (self.root / host.PIN).parent.mkdir(parents=True)
        (self.root / host.PIN).write_text(json.dumps(self.pin))
        (self.root / "tools").mkdir()
        shutil.copy(ROOT / "tools/build_guard.zsh", self.root / "tools")
        for file in install.FILES:
            shutil.copy(ROOT / f"tools/{file}.py", self.root / "tools")
        self.revision = commit(self.root)
        git(self.root, "update-ref", host.MAIN, self.revision)
        git(self.root, "worktree", "add", "-q", "--detach", self.other)
        self.store = sessions.storage(self.root)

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

    def test_cross_rejects_other_tree_stale_pin_and_redirected_output(self):
        with self.assertRaisesRegex(ValueError, "registered"), host.cross(self.root, "linux", "arm64", self.other):
            self.fail()
        (self.other / host.PIN).write_text(json.dumps(dict(self.pin, version="158.0.1.1")))
        with self.assertRaisesRegex(ValueError, "Stale"), host.cross(self.other, "linux", "arm64"):
            self.fail()
        (self.sources["linux"] / "out").symlink_to(self.base)
        with self.assertRaisesRegex(ValueError, "Unsafe"), host.cross(self.root, "linux", "arm64"):
            self.fail()
        self.assertFalse((self.store / host.PENDING).exists())

    def test_direct_call_keeps_package_cwd_and_refuses_output_overrides(self):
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

    def test_installed_snapshot_works_in_stale_worktree_and_preserves_unrelated_tools(self):
        install.stage(self.root, self.home, self.revision)
        with self.assertRaises(ValueError):
            install.stage(self.root, self.home, self.revision)
        shutil.rmtree(self.other / "tools")
        tool = self.base / "cargo"
        tool.write_text('#!/bin/sh\nprintf "%s" "$1"\n')
        tool.chmod(0o700)
        env = dict(os.environ, PATH=f"{self.home}/bin:{self.base}:{os.environ['PATH']}")
        for folder, arg in ((self.base, "build"), (self.other, "--version")):
            result = subprocess.check_output(["cargo", arg], cwd=folder, env=env, text=True)
            self.assertEqual(result, arg)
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
        path = subprocess.check_output(
            [
                "zsh",
                "-f",
                "-c",
                'source "$1"; source "$1"; cd "$2"; print -r -- "$PATH"; cd "$3"; print -r -- "$PATH"',
                "zsh",
                destination / "tools/build_guard.zsh",
                self.other,
                self.base,
            ],
            env=dict(os.environ, HOME=str(home)),
            cwd=self.base,
            text=True,
        ).splitlines()
        self.assertEqual(path[0].split(":").count(str(destination / "bin")), 1)
        self.assertEqual(path[0].split(":")[0], str(destination / "bin"))
        self.assertNotIn(str(destination / "bin"), path[1].split(":"))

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
        self.assertEqual(guard.dispatch(self.root, self.root, "make", ["linux-build"]), 0)
        adapter.write_text("raise AssertionError")
        with self.assertRaisesRegex(ValueError, "Requalify"):
            guard.dispatch(self.root, self.root, "make", ["linux-build"])

    def test_ci_finds_unregistered_local_builders(self):
        (self.root / "unmanaged.sh").write_text("cargo test --locked\nswift build\nninja -C out chrome\n")
        (self.root / "compile.py").write_text('run("/bin/cargo", "check")\n')
        git(self.root, "add", "unmanaged.sh", "compile.py")
        with patch.object(policy, "ROOT", self.root):
            files = dict(policy.inventory())
            self.assertEqual(files["unmanaged.sh"], 3)
            self.assertEqual(files["compile.py"], 1)
            self.assertEqual(policy.main(), 1)

    def test_scratch_variable_is_not_a_lease(self):
        with patch.dict(os.environ, AVEN_BUILD_SCRATCH=str(self.base)), self.assertRaises(FileNotFoundError):
            sessions.current(self.root)


if __name__ == "__main__":
    unittest.main()
