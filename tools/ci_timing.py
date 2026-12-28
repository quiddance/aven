"""Read Aven CI job timing metadata with gh. No workflow logs or write operations."""

import argparse
import json
import re
import statistics
import subprocess
from collections import Counter, defaultdict
from datetime import datetime

from release_plan import REPO, URL


def actions(endpoint):
    cmd = ["gh", "api", "--method", "GET", f"repos/{REPO}/actions/{endpoint}"]
    return json.loads(subprocess.check_output(cmd, text=True, timeout=30))


def jobs_for(run_id):
    jobs = []
    for page in range(1, 11):
        data = actions(f"runs/{run_id}/jobs?filter=all&per_page=100&page={page}")
        jobs.extend(data["jobs"])
        if len(jobs) == data["total_count"] and len({j["id"] for j in jobs}) == len(jobs):
            return jobs
        if len(data["jobs"]) < 100:
            break
    raise ValueError(f"Incomplete or changing job list for run {run_id}. Retry the report.")


def seconds(start, end):
    if not start or not end:
        return None
    delta = datetime.fromisoformat(end.replace("Z", "+00:00")) - datetime.fromisoformat(start.replace("Z", "+00:00"))
    return int(delta.total_seconds()) if delta.total_seconds() >= 0 else None


def median(values):
    known = [n for n in values if n is not None]
    return f"{statistics.median(known):g} ({len(known)})" if known else "—"


def report(runs):
    groups = defaultdict(list)
    for run in runs:
        groups[run["event"]].append(run)
    print("# Aven CI timings\n")
    print("Medians use seconds (sample count). Runner minutes include completed work across attempts.\n")
    for event, group in sorted(groups.items()):
        print(f"## {event} · {len(group)} run{'s' if len(group) != 1 else ''}\n")
        print("| Run | Result | Attempts | Required result (s) | Runner min | Jobs excluding skips |")
        print("|---|---|---:|---:|---:|---|")
        by_name = defaultdict(list)
        gates = []
        for run in group:
            run_id = run["id"]
            attempt = run["run_attempt"]
            gate = None
            runtime = 0
            names = set()
            for job in jobs_for(run_id):
                if job["conclusion"] == "skipped":
                    continue
                wait = work = None
                if job["runner_id"]:
                    wait = seconds(job["created_at"], job["started_at"])
                    work = seconds(job["started_at"], job["completed_at"])
                runtime += work or 0
                # A PR can change job names. Keep control characters and markup out of the report.
                name = re.sub(r"[^a-zA-Z0-9 /()._-]", "?", job["name"])
                names.add(name)
                by_name[name].append((wait, work, job["conclusion"] or "pending"))
                if job["name"] == "Aven required checks" and job["run_attempt"] == attempt and work is not None:
                    gate = seconds(run["created_at"], job["completed_at"])
            if run["conclusion"] == "success" and attempt == 1:
                gates.append(gate)
            link = f"[{run_id}]({URL}/actions/runs/{run_id})"
            result = run["conclusion"] or run["status"]
            checks = ", ".join(sorted(names)) or "—"
            print(
                f"| {link} | {result} | {attempt} | {gate if gate is not None else '—'} | {runtime / 60:.2f} | {checks} |"
            )
        print(f"\nMedian time to required result for first-attempt successes (s) {median(gates)}\n")
        print("| Job | Outcomes | Median wait | Median runtime | Runner min |")
        print("|---|---|---:|---:|---:|")
        for name, samples in sorted(by_name.items()):
            waits, durations, outcomes = zip(*samples, strict=True)
            counts = ", ".join(f"{k} {v}" for k, v in sorted(Counter(outcomes).items()))
            minutes = sum(n for n in durations if n is not None) / 60
            print(f"| {name} | {counts} | {median(waits)} | {median(durations)} | {minutes:.2f} |")
        print()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--limit", type=int, default=20, help="Recent workflow runs to include (1–100)")
    parser.add_argument("--run", type=int, action="append", help="Specific Aven CI run ID, repeatable")
    args = parser.parse_args()
    if not 1 <= args.limit <= 100:
        parser.error("Use a limit between 1 and 100")
    if args.run:
        runs = [actions(f"runs/{run_id}") for run_id in dict.fromkeys(args.run)]
    else:
        runs = actions(f"workflows/ci.yml/runs?per_page={args.limit}")["workflow_runs"]
    if any(run["path"] != ".github/workflows/ci.yml" for run in runs):
        parser.error("Expected Aven CI run IDs")
    report(runs)


if __name__ == "__main__":
    main()
