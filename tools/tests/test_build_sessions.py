import os
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_sessions as sessions


class SessionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.store = self.root / ".local/build-sessions"
        self.store.mkdir(mode=0o700, parents=True)
        for name, value in (("storage", self.store), ("git", "fixture")):
            mock = patch.object(sessions, name, return_value=value)
            mock.start()
            self.addCleanup(mock.stop)
        self.handles = patch.object(sessions, "check_handles")
        self.guard = self.handles.start()
        self.addCleanup(self.handles.stop)
        space = patch.object(sessions.shutil, "disk_usage")
        self.free = space.start()
        self.free.return_value.free = 20 * sessions.GIB
        self.addCleanup(space.stop)

    def execute(self, script, timeout=15):
        return sessions.run(self.root, "fixture", [sys.executable, "-c", script], timeout)

    def pending(self):
        path = self.store / "pending.json"
        record = sessions.read_record(path)
        return self.store / record["name"]

    def recover(self):
        with sessions.lease(self.store) as lock:
            sessions.reconcile(self.store, lock)

    def test_private_targets_survive_only_until_exit(self):
        for code in (0, 7):
            result = self.execute(
                "from pathlib import Path\nimport os\n"
                "e=os.environ\nroot=Path(e['AVEN_BUILD_SCRATCH'])\n"
                "assert e['CARGO_INCREMENTAL']==e['CARGO_PROFILE_DEV_DEBUG']==e['CARGO_PROFILE_TEST_DEBUG']=='0'\n"
                "assert Path(e['CARGO_TARGET_DIR'])==Path(e['CARGO_BUILD_BUILD_DIR'])==root/'cargo'\n"
                "assert not list((root/'cargo').iterdir())\n"
                "(root/'cargo'/'output').write_text('test')\n"
                "with open('targets','a') as out: print(root,file=out)\n"
                f"raise SystemExit({code})"
            )
            self.assertEqual(result, code)
            self.assertFalse((self.store / "pending.json").exists())
            self.assertEqual(sessions.read_record(self.store / "last.json")["result"], code)
        paths = (self.root / "targets").read_text().splitlines()
        self.assertEqual(len(set(paths)), 2)
        self.assertFalse(any(Path(path).exists() for path in paths))

    def test_timeout_and_cancellation(self):
        with self.assertRaisesRegex(ValueError, "timed out"):
            self.execute("import time; time.sleep(30)", timeout=0.25)
        self.assertFalse(list(self.store.glob("run-*")))
        self.assertEqual(
            self.execute("import os,signal,time; os.kill(os.getppid(),signal.SIGTERM); time.sleep(30)"),
            128 + signal.SIGTERM,
        )
        self.assertFalse(list(self.store.glob("run-*")))

    def test_busy_low_space_and_oversize(self):
        with sessions.lease(self.store), self.assertRaisesRegex(ValueError, "owns"):
            self.execute("pass")
        self.free.return_value.free = 0
        with self.assertRaisesRegex(ValueError, "Insufficient"):
            self.execute("pass")
        self.assertFalse(list(self.store.glob("run-*")))
        self.free.return_value.free = 20 * sessions.GIB
        with (
            patch.object(sessions, "usage", return_value=sessions.LIMIT + 1),
            self.assertRaisesRegex(ValueError, "exceeded"),
        ):
            self.execute("pass")
        self.assertFalse(list(self.store.glob("run-*")))

    def strand(self):
        self.guard.side_effect = ValueError("blocked")
        with self.assertRaisesRegex(ValueError, "blocked"):
            self.execute("pass")
        self.guard.side_effect = None
        return self.pending()

    def test_interrupted_run_and_active_group(self):
        directory = self.strand()
        with patch.object(sessions, "group_alive", return_value=True), self.assertRaisesRegex(ValueError, "running"):
            self.recover()
        self.assertTrue(directory.is_dir())
        self.assertEqual(self.execute("pass"), 0)
        self.assertFalse(directory.exists())

    def test_refuse_changed_generation_and_unknown_roots(self):
        directory = self.strand()
        directory.rename(self.root / "old")
        directory.mkdir()
        with self.assertRaisesRegex(ValueError, "Changed session"):
            self.recover()
        self.assertTrue(directory.is_dir())
        self.assertTrue((self.root / "old").is_dir())

    def test_external_link_or_unknown_area_stops_cleanup(self):
        directory = self.strand()
        protected = self.root / "keep"
        protected.write_text("keep")
        os.link(protected, directory / "cargo/link")
        with self.assertRaisesRegex(ValueError, "hard links"):
            self.recover()
        (directory / "cargo/link").unlink()
        (directory / "unexpected").write_text("do not touch")
        with self.assertRaisesRegex(ValueError, "Changed area"):
            self.recover()
        self.assertTrue((directory / "unexpected").exists())
        self.assertEqual(protected.read_text(), "keep")

    def test_symlinks_never_traversed(self):
        directory = self.strand()
        (directory / "swift").rename(directory / "saved")
        (directory / "swift").symlink_to(self.root)
        with self.assertRaises(ValueError):
            self.recover()
        (directory / "swift").unlink()
        (directory / "saved").rename(directory / "swift")
        (directory / "swift/debug").symlink_to(self.root)
        self.recover()
        self.assertTrue(self.store.is_dir())

    def test_unregistered_run_blocks_new_producer(self):
        unregistered = self.store / "run-unknown"
        unregistered.mkdir()
        with self.assertRaisesRegex(ValueError, "Unregistered"):
            self.execute("pass")
        self.assertTrue(unregistered.is_dir())

    @unittest.skipUnless(shutil.which("lsof"), "requires lsof")
    def test_open_handle_retained_until_closed(self):
        directory = self.strand()
        self.handles.stop()
        with (directory / "tmp/busy").open("w"), self.assertRaisesRegex(ValueError, "[Oo]pen"):
            self.recover()
        self.assertTrue(directory.is_dir())
        self.recover()
        self.assertFalse(directory.exists())

    @unittest.skipUnless(shutil.which("cargo"), "requires Cargo")
    def test_real_cargo_switch_a_b_a(self):
        for case in ("a", "b"):
            root = self.root / case
            (root / "src").mkdir(parents=True)
            (root / "Cargo.toml").write_text('[package]\nname="session_fixture"\nversion="0.0.0"\nedition="2021"\n')
            (root / "src/lib.rs").write_text(
                '#[test] fn marker() { std::fs::write("ran", "' + case + '").unwrap(); }\n'
            )
        for case in ("a", "b", "a"):
            root = self.root / case
            (root / "ran").write_text("")
            self.assertEqual(sessions.run(root, "cargo", ["cargo", "test", "--offline", "--quiet"]), 0)
            self.assertEqual((root / "ran").read_text(), case)
            self.assertFalse((root / "target").exists())
            self.assertFalse(list(self.store.glob("run-*")))

    def test_change_between_inventory_and_removal(self):
        directory = self.strand()

        def inject(*args):
            (directory / "cargo/new").write_text("preserve")

        self.guard.side_effect = inject
        with self.assertRaisesRegex(ValueError, "Build changed"):
            self.recover()
        self.assertEqual((directory / "cargo/new").read_text(), "preserve")

    def test_missing_area_only_allowed_after_retirement_started(self):
        directory = self.strand()
        (directory / "swift").rmdir()
        with self.assertRaisesRegex(ValueError, "missing session"):
            self.recover()
        path = self.store / "pending.json"
        record = sessions.read_record(path)
        record["retiring"] = True
        sessions.write_record(path, record)
        self.recover()
        self.assertFalse(directory.exists())

    def test_early_folio_failure_keeps_generated_project_inside_session(self):
        subprocess.run(["git", "init", "--quiet", self.root], check=True)
        tools = self.root / "tools"
        shutil.copytree(
            sessions.ROOT / "tools/folio-eidos", tools / "folio-eidos", ignore=shutil.ignore_patterns("target")
        )
        for name in ("engine.py", "build_sessions.py"):
            shutil.copyfile(sessions.ROOT / "tools" / name, tools / name)
        sdk = self.root / "sdk"
        (sdk / "eidos").mkdir(parents=True)
        fake = self.root / "cargo"
        fake.write_text("#!/bin/sh\nexit 33\n")
        fake.chmod(0o700)
        with patch.dict(
            os.environ,
            PYTHON=sys.executable,
            PATH=str(self.root) + os.pathsep + os.environ["PATH"],
            AVEN_FOLIO_SDK=str(sdk),
        ):
            self.guard.side_effect = ValueError("inspect")
            with self.assertRaisesRegex(ValueError, "inspect"):
                sessions.run(self.root, "folio", ["sh", tools / "folio-eidos/build.sh"])
            self.guard.side_effect = None
        stage = self.pending() / "stage"
        self.assertEqual((stage / "eidos").resolve(), sdk / "eidos")
        self.assertTrue(list(stage.glob("macos.*/tools/folio-eidos/Cargo.toml")))
        self.assertFalse(list(sdk.glob("macos.*")))
        self.recover()
        self.assertTrue((sdk / "eidos").is_dir())

    def test_crash_at_receipt_rotation(self):
        with (
            patch.object(sessions, "finish", side_effect=OSError("stopped")),
            self.assertRaisesRegex(OSError, "stopped"),
        ):
            self.execute("pass")
        self.assertFalse(self.pending().exists())
        self.recover()
        self.assertFalse((self.store / "pending.json").exists())

    def test_reject_output_overrides(self):
        for command in (
            ["cargo", "test", "--target-dir", "/elsewhere"],
            ["cargo", "build", "-qr"],
            ["cargo", "build", "-r"],
            ["swift", "test", "--scratch-path=/elsewhere"],
        ):
            with patch.object(sys, "argv", ["build_sessions.py", "run", *command]), self.assertRaises(ValueError):
                sessions.main()

    def test_swift_receives_explicit_scratch(self):
        script = self.root / "swift"
        script.write_text(
            '#!/bin/sh\ntest "$1" = build && test "$2" = --scratch-path && test "$3" = "$AVEN_BUILD_SCRATCH/swift"\n'
        )
        script.chmod(0o700)
        with patch.dict(os.environ, PATH=str(self.root) + os.pathsep + os.environ["PATH"]):
            self.assertEqual(sessions.run(self.root, "swift", ["swift", "build"]), 0)


class GuardTests(unittest.TestCase):
    def test_imported_runner_rejects_git_directory_overrides(self):
        with patch.dict(os.environ, GIT_COMMON_DIR="/other"), self.assertRaisesRegex(ValueError, "Git path overrides"):
            sessions.run(sessions.ROOT, "folio", ["unused"])

    def test_failed_or_incomplete_scan_never_authorizes_removal(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp).resolve()
            with sessions.lease(path) as lock, patch.object(subprocess, "run") as scan:
                scan.return_value.stderr = b"warning: cannot stat local files"
                with self.assertRaisesRegex(ValueError, "Incomplete"):
                    sessions.check_handles(lock, path / "run", set())
                scan.return_value.stderr = b""
                scan.return_value.stdout = b""
                with self.assertRaisesRegex(ValueError, "missed"):
                    sessions.check_handles(lock, path / "run", set())
