"""Exercise the inline merge gate with GitHub job and step outcomes."""

import itertools
import json
import os
import subprocess
import sys
import textwrap
import unittest
from pathlib import Path

WORKFLOW = (Path(__file__).resolve().parents[2] / ".github/workflows/ci.yml").read_text()
GATE = textwrap.dedent(WORKFLOW.split("  required:\n")[1].split("python3 - <<'PY'\n")[1].split("\n          PY")[0])
MAC = ("mac", "tooling", "updater", "folio")


def results(*enabled):
    selected = {name: name in enabled for name in (*MAC, "core", "vpn", "native", "adblock")}
    jobs = {"plan": {"result": "success", "outputs": {"jobs": json.dumps(selected)}}}
    for job in selected.keys() - set(MAC):
        jobs[job] = {"result": "success" if selected[job] else "skipped"}
    outputs = {key: "success" if selected[key] else "skipped" for key in MAC if any(selected[k] for k in MAC)}
    jobs["mac"] = {"result": "success" if outputs else "skipped", "outputs": outputs}
    return jobs


class RequiredChecks(unittest.TestCase):
    def check_gate(self, jobs, *, passes=False):
        run = subprocess.run(
            [sys.executable, "-c", GATE],
            env=dict(os.environ, RESULTS=json.dumps(jobs)),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(run.returncode == 0, passes, (jobs, run.stdout, run.stderr))

    def test_all_mac_plans_including_no_runner(self):
        for flags in itertools.product((False, True), repeat=len(MAC)):
            enabled = itertools.compress(MAC, flags)
            self.check_gate(results(*enabled), passes=True)
        self.check_gate(results("core", "native", "adblock", "vpn", *MAC), passes=True)

    def test_step_cannot_be_lost_or_run_outside_plan(self):
        for key in MAC:
            for outcome in ("skipped", "cancelled", "failure", None):
                jobs = results(*MAC)
                if outcome is None:
                    del jobs["mac"]["outputs"][key]
                else:
                    jobs["mac"]["outputs"][key] = outcome
                self.check_gate(jobs)
        jobs = results("tooling")
        jobs["mac"]["outputs"]["mac"] = "success"
        self.check_gate(jobs)

    def test_failure_or_missing_job_blocks_even_with_successful_steps(self):
        for job in ("mac", "plan", "core"):
            for outcome in ("skipped", "failure", "cancelled"):
                jobs = results("mac", "core")
                jobs[job]["result"] = outcome
                self.check_gate(jobs)
        jobs = results("tooling")
        del jobs["vpn"]
        self.check_gate(jobs)
        jobs = results("mac")
        jobs["plan"]["outputs"]["jobs"] = jobs["plan"]["outputs"]["jobs"].replace("true", "1")
        self.check_gate(jobs)
