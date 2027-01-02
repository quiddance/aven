import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import chromium_host as host
import refresh_chromium as job

from tools.tests.test_chromium_host import NEXT, PIN, commit, git


class RefreshTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        parent = Path(temp.name).resolve()
        self.remote = parent / "remote"
        self.root = parent / "aven"
        self.other = parent / "other"
        self.lock = self.remote / host.PIN
        self.lock.parent.mkdir(parents=True)
        self.lock.write_text(json.dumps(PIN))
        self.first = commit(self.remote)
        git(self.remote, "branch", "-M", "main")
        self.origin = self.remote.as_uri()
        git(parent, "clone", "-q", self.origin, self.root)
        git(self.root, "worktree", "add", "-q", "--detach", self.other)
        self.store = job.sessions.storage(self.root)
        origin = patch.object(job, "ORIGIN", self.origin)
        origin.start()
        self.addCleanup(origin.stop)

    def advance(self):
        self.lock.write_text(json.dumps(NEXT))
        return commit(self.remote)

    def test_refresh_only_shared_ref(self):
        with patch.object(job, "git", wraps=job.git) as calls:
            self.assertEqual(job.refresh(self.root), "current")
            self.assertFalse(any(c.args[1] == "fetch" for c in calls.call_args_list))
        new = self.advance()
        git(self.remote, "tag", "unrelated")
        git(self.remote, "branch", "unrelated")
        fetch = self.root / ".git/FETCH_HEAD"
        fetch.write_text("foreground operation")
        local = self.other / host.PIN
        local.write_text("staged")
        git(self.other, "add", host.PIN)
        local.write_text("draft")
        self.assertIn(new, job.refresh(self.root))
        self.assertEqual(fetch.read_text(), "foreground operation")
        self.assertEqual(git(self.root, "tag"), "")
        self.assertNotIn("unrelated", git(self.root, "branch", "-r"))
        for tree in (self.root, self.other):
            self.assertEqual(host.active(tree)[1], NEXT)
            self.assertEqual(git(tree, "rev-parse", "HEAD"), self.first)
        self.assertEqual(local.read_text(), "draft")
        self.assertEqual(git(self.other, "show", f":{host.PIN}"), "staged")

    def test_defer_busy_or_interrupted_producer_then_retry(self):
        self.advance()
        with job.sessions.lease(self.store, "chromium.lock"), self.assertRaisesRegex(ValueError, "owns"):
            job.refresh(self.root)
        self.assertEqual(host.active(self.other)[1], PIN)
        pending = self.store / host.PENDING
        pending.touch()
        with self.assertRaisesRegex(ValueError, "Interrupted"):
            job.refresh(self.root)
        self.assertEqual(host.active(self.other)[1], PIN)
        pending.unlink()
        job.refresh(self.root)
        self.assertEqual(host.active(self.other)[1], NEXT)

    def test_slow_poll_never_overwrites_foreground_fetch(self):
        self.advance()
        original = job.git

        def race(root, *args):
            if args[0] == "update-ref":
                self.lock.write_text(json.dumps(dict(NEXT, commit="a" * 40)))
                commit(self.remote)
                git(self.root, "fetch", "-q", "origin", "main")
            return original(root, *args)

        with patch.object(job, "git", side_effect=race), self.assertRaisesRegex(ValueError, "update-ref"):
            job.refresh(self.root)
        self.assertEqual(git(self.root, "rev-parse", host.MAIN), git(self.remote, "rev-parse", "HEAD"))

    def test_reject_invalid_pin_and_rewind(self):
        self.lock.write_text("{}")
        commit(self.remote)
        with self.assertRaisesRegex(ValueError, "Invalid Chromium lock"):
            job.refresh(self.root)
        self.assertEqual(host.active(self.other)[1], PIN)
        self.advance()
        job.refresh(self.root)
        git(self.remote, "checkout", "-q", "--detach")
        git(self.remote, "branch", "-f", "main", self.first)
        with self.assertRaisesRegex(ValueError, "merge-base"):
            job.refresh(self.root)
        self.assertEqual(host.active(self.other)[1], NEXT)

    def test_invalid_pin_already_fetched_is_never_reported_current(self):
        self.lock.write_text("{}")
        commit(self.remote)
        git(self.root, "fetch", "-q", "origin", "main")
        with self.assertRaisesRegex(ValueError, "Invalid Chromium lock"):
            job.refresh(self.root)

    def test_offline_and_changed_origin(self):
        self.remote.rename(self.remote.with_name("offline"))
        with self.assertRaisesRegex(ValueError, "ls-remote"):
            job.refresh(self.root)
        git(self.root, "remote", "set-url", "origin", "file:///unrelated")
        with self.assertRaisesRegex(ValueError, "HTTPS origin"):
            job.refresh(self.root)
        self.assertEqual(host.active(self.other)[1], PIN)

    def test_job_uses_private_driver_and_never_prompts(self):
        config = job.agent()
        self.assertTrue(config["RunAtLoad"])
        self.assertEqual(config["StartInterval"], 60)
        self.assertEqual(config["ProgramArguments"][1:4], ["-I", "-B", "-S"])
        with patch.object(job.subprocess, "Popen") as spawn:
            spawn.return_value.__enter__.return_value.communicate.return_value = ("", "")
            spawn.return_value.__enter__.return_value.returncode = 0
            job.git(self.root, "ls-remote")
        env = spawn.call_args.kwargs["env"]
        self.assertEqual(env["GIT_TERMINAL_PROMPT"], "0")
        self.assertEqual(env["GIT_ASKPASS"], "/usr/bin/false")
