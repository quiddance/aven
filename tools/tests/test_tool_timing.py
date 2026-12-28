import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import tool_timing as timing


@unittest.skipUnless(sys.platform in ("darwin", "linux"), "POSIX host timing")
class ToolTimingTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.env = {key: value for key, value in os.environ.items() if not key.startswith(("GIT_", "AVEN_TIMING_"))}
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        subprocess.run(["git", "init", "-q"], cwd=self.root, env=self.env, check=True)
        self.data = self.root / ".local/tool-timing/totals.json"
        self.tool = [sys.executable, "-B", timing.__file__]

    def call(self, *args, check=True, cwd=None, **env):
        return subprocess.run(
            self.tool + list(args),
            cwd=cwd or self.root,
            env=self.env | env,
            text=True,
            capture_output=True,
            check=check,
            timeout=10,
        )

    def state(self):
        return json.loads(self.data.read_bytes())

    def test_off_by_default_and_opt_out(self):
        cmd = ("run", "git", "--", sys.executable, "-c", "print(17)")
        self.assertEqual(self.call(*cmd).stdout, "17\n")
        self.assertFalse(self.data.parent.exists())
        self.call("start", AVEN_TIMING_OFF="1")
        self.assertFalse(self.data.exists())
        self.call("start")
        self.assertEqual(self.call(*cmd, AVEN_TIMING_OFF="1").stdout, "17\n")
        self.assertFalse(self.state()["totals"])
        self.call("stop")
        self.assertFalse(self.data.exists())

    def test_privacy_streams_exit_codes_and_usage(self):
        self.call("start")
        prog = "import sys; print(sys.argv[1]); print('private stderr',file=sys.stderr); sys.exit(9)"
        result = self.call(
            "run",
            "--retry",
            "--cache",
            "warm",
            "test",
            "--",
            sys.executable,
            "-c",
            prog,
            "private argument",
            check=False,
            PRIVATE_DATA="private environment",
        )
        self.assertEqual(
            (result.stdout, result.stderr, result.returncode), ("private argument\n", "private stderr\n", 9)
        )
        self.assertEqual(self.call("run", "test", "--", "/missing-private-command", check=False).returncode, 127)
        self.call("lock", "test", "45")
        self.assertIn("test 2 2 1 0 1 1", self.call("report").stdout)
        for item in self.data.parent.iterdir():
            self.assertEqual(item.stat().st_mode & 0o077, 0)
            for marker in ("private", str(self.root), sys.executable, prog):
                self.assertNotIn(marker, item.read_text())
        row = self.state()["totals"]["test"]
        self.assertEqual(row["lock_ms"], 45)
        self.assertEqual(row["lock_samples"], 1)
        self.assertGreater(row["peak_bytes"], 0)
        self.assertGreater(row["cpu_s"], 0)
        self.assertEqual(row["wall_ns"], row["sum_ns"])
        self.assertNotIn("since", row)
        self.assertEqual(self.data.parent.stat().st_mode & 0o077, 0)

    def test_window_is_fixed_and_expires(self):
        self.call("start")
        original = self.state()
        self.call("start")
        self.assertEqual(self.state(), original)
        original["start"] = time.time() - timing.WINDOW - 10
        self.data.write_text(json.dumps(original))
        self.call("lock", "style", "10")
        self.assertIn("complete", self.call("start").stdout)
        self.assertEqual(self.call("run", "style", "--", sys.executable, "-c", "print(19)").stdout, "19\n")
        self.assertEqual(self.state(), original)
        original["start"] = time.time() - timing.RETENTION - 10
        self.data.write_text(json.dumps(original))
        self.assertIn("off", self.call("report").stdout)
        self.assertFalse(self.data.exists())

    def test_worktrees_share_one_window_and_fixed_families(self):
        self.call("start")
        self.call(
            "run",
            "git",
            "--",
            "git",
            "-c",
            "user.name=fixture",
            "-c",
            "user.email=test@example.org",
            "commit",
            "-qm",
            "fixture",
            "--allow-empty",
        )
        self.call("run", "git", "--", "git", "worktree", "add", "--detach", "peer")
        self.call("lock", "build", "9", cwd=self.root / "peer")
        self.assertEqual(self.state()["totals"]["build"]["lock_ms"], 9)
        self.assertNotEqual(self.call("lock", "private", "3", check=False).returncode, 0)
        self.assertNotEqual(self.call("lock", "build", "-1", check=False).returncode, 0)
        self.assertNotIn("private", self.data.read_text())

    def held_command(self):
        program = """import time, pathlib
pathlib.Path('ready').touch()
until=time.monotonic()+10
while not pathlib.Path('release').exists() and time.monotonic()<until:
    time.sleep(0.01)
"""
        proc = subprocess.Popen(
            self.tool + ["run", "test", "--", sys.executable, "-c", program], cwd=self.root, env=self.env
        )
        self.addCleanup(proc.wait, timeout=15)
        self.addCleanup((self.root / "release").touch)
        deadline = time.monotonic() + 8
        while not (self.root / "ready").exists():
            self.assertIsNone(proc.poll())
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.01)
        return proc

    def test_overlapping_wall_time_is_charged_once(self):
        self.call("start")
        outer = self.held_command()
        for family in ("test", "build"):
            self.call("run", family, "--", sys.executable, "-c", "pass")
        (self.root / "release").touch()
        self.assertEqual(outer.wait(timeout=10), 0)
        rows = self.state()["totals"]
        self.assertEqual(rows["all"]["runs"], 3)
        self.assertEqual(rows["all"]["wall_ns"], rows["test"]["wall_ns"])
        self.assertLess(rows["test"]["wall_ns"], rows["test"]["sum_ns"])
        self.assertNotIn("since", rows["all"])

    def test_late_completion_cannot_restore_stopped_sample(self):
        self.call("start")
        proc = self.held_command()
        self.call("stop")
        self.call("start")
        (self.root / "release").touch()
        self.assertEqual(proc.wait(timeout=10), 0)
        self.assertEqual(self.state()["totals"], {})

    def test_previous_window_cannot_charge_idle_time_to_replacement(self):
        self.call("start")
        proc = self.held_command()
        self.call("stop")
        self.call("start")
        for _ in range(2):
            self.call("run", "test", "--", sys.executable, "-c", "pass")
        (self.root / "release").touch()
        self.assertEqual(proc.wait(timeout=10), 0)
        for row in self.state()["totals"].values():
            self.assertEqual(row["runs"], 2)
            self.assertEqual(row["wall_ns"], row["sum_ns"])
            self.assertNotIn("since", row)
        self.assertEqual((self.data.parent / "guard").stat().st_size, 0)

    def test_refuse_redirected_output(self):
        self.data.parent.parent.symlink_to(self.root, target_is_directory=True)
        self.assertNotEqual(self.call("start", check=False).returncode, 0)
        self.assertFalse(self.data.exists())

    def test_broken_storage_cannot_skip_or_repeat_command(self):
        self.call("start")
        for stage in ("before", "malformed totals", "after"):
            program = "print('ran'); raise SystemExit(7)"
            if stage == "before":
                self.data.write_text("broken")
            elif stage == "malformed totals":
                self.data.write_text(json.dumps({"start": time.time(), "totals": None}))
            else:
                self.data.unlink()
                self.call("start")
                program = "open('.local/tool-timing/totals.json', 'w').write('broken'); " + program
            result = self.call("run", "test", "--", sys.executable, "-c", program, check=False)
            self.assertEqual((result.returncode, result.stdout), (7, "ran\n"))
            self.assertIn("timing", result.stderr.lower())
            self.assertNotIn("broken", result.stderr)

    def test_termination_is_forwarded_and_does_not_leak_active_time(self):
        self.call("start")
        proc = self.held_command()
        proc.terminate()
        self.assertEqual(proc.wait(timeout=5), 143)
        row = self.state()["totals"]["all"]
        self.assertEqual(row["failures"], 1)
        self.assertNotIn("since", row)

    def test_nested_commands_do_not_double_count(self):
        self.call("start")
        self.call("run", "test", "--", *self.tool, "run", "git", "--", "git", "status")
        rows = self.state()["totals"]
        self.assertEqual(rows["all"]["runs"], 1)
        self.assertNotIn("git", rows)
