import io
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ci_timing as ci
from ci_swift import timings


class TimingTests(unittest.TestCase):
    def test_unstarted_jobs_and_retry_gate(self):
        run = dict(id=7, event="push", run_attempt=2, conclusion="success", created_at="2026-12-27T12:00:00Z")
        job = dict(
            name="Aven required checks",
            runner_id=1,
            run_attempt=2,
            conclusion="success",
            created_at="2026-12-27T12:01:00Z",
            started_at="2026-12-27T12:01:03Z",
            completed_at="2026-12-27T12:01:33Z",
        )
        jobs = [
            job,
            dict(
                job,
                run_attempt=1,
                conclusion="failure",
                created_at="2026-12-27T12:00:00Z",
                started_at="2026-12-27T12:00:03Z",
                completed_at="2026-12-27T12:00:33Z",
            ),
            dict(job, name="tooling", runner_id=0, conclusion="cancelled"),
            dict(job, name="unused", conclusion="skipped"),
            dict(job, name="native", completed_at=None, conclusion=None),
        ]
        with patch.object(ci, "jobs_for", return_value=jobs), patch("sys.stdout", new_callable=io.StringIO) as out:
            ci.report([run, dict(run, id=8, event="pull_request")])
        text = out.getvalue()
        self.assertIn("## push", text)
        self.assertIn("## pull_request", text)
        self.assertIn("| success | 2 | 93 | 1.00 |", text)
        self.assertIn("| tooling | cancelled 1 | — | — | 0.00 |", text)
        self.assertIn("| native | pending 1 | 3 (1) | — | 0.00 |", text)
        self.assertNotIn("unused", text)
        self.assertNotIn("93 (1)", text)

    def test_pagination_does_not_silently_undercount(self):
        first = dict(total_count=101, jobs=[dict(id=i) for i in range(100)])
        with patch.object(ci, "actions", side_effect=[first, dict(total_count=101, jobs=[dict(id=100)])]):
            self.assertEqual(len(ci.jobs_for(7)), 101)
        with patch.object(ci, "actions", side_effect=[first, dict(total_count=101, jobs=[dict(id=0)])]):
            self.assertRaises(ValueError, ci.jobs_for, 7)

    def test_swift_build_and_suite_times_are_distinct(self):
        lines = [
            "Build complete! (503.35s)",
            "Executed 1747 tests, with 11 tests skipped and 0 failures (0 unexpected) in 216.565 (217.006) seconds",
        ]
        self.assertEqual(timings(lines), "Swift test build — 503.35 s. XCTest elapsed — 217.006 s.")
        self.assertEqual(timings([]), "Swift test build — unknown. XCTest elapsed — unknown.")
