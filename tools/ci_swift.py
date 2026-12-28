"""Run the complete macOS XCTest suite and report failures without losing build errors."""

import os
import re
import subprocess
from pathlib import Path

CASE = re.compile(r"Test Case '-\[([\w.]+ \w+)\]' (passed|skipped|failed) \(")
TOTAL = re.compile(r"Executed (\d+) tests?, with (?:\d+ tests? skipped and )?(\d+) failures? \((\d+) unexpected\)")
BUILD = re.compile(r"^Build complete! \(([0-9.]+)s\)")
ELAPSED = re.compile(r" in [0-9.]+ \(([0-9.]+)\) seconds")


def timings(lines):
    build = elapsed = "unknown"
    for line in lines:
        if match := BUILD.match(line):
            build = match[1] + " s"
        if TOTAL.search(line):
            match = ELAPSED.search(line)
            elapsed = match[1] + " s" if match else "unknown"
    return f"Swift test build — {build}. XCTest elapsed — {elapsed}."


def report(lines, code):
    results = {}
    final = None
    suite = False
    for line in lines:
        if match := CASE.search(line):
            results[match[1]] = match[2]
        if line.startswith("Test Suite 'All tests' "):
            suite = "passed at " in line or "failed at " in line
        if suite and (match := TOTAL.search(line)):
            final = tuple(map(int, match.groups()))
    if not final or final[0] != len(results) or not results:
        raise ValueError("Missing or incomplete macOS test run")
    failures = sorted(name for name, outcome in results.items() if outcome == "failed")
    if code != int(bool(failures)) or bool(failures) != bool(final[1]):
        raise ValueError("Build, process or test summary error")
    return dict(failed=failures, total=final[0], assertions=final[1], unexpected=final[2])


def require_success(data):
    if data["failed"] or data["assertions"] or data["unexpected"]:
        raise SystemExit("macOS tests failed. See the job summary for the failing cases.")


def run():
    lines = []
    with subprocess.Popen(
        ["swift", "test", "-c", "release"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
    ) as proc:
        for line in proc.stdout:
            print(line, end="", flush=True)
            if "Test Case " in line or "Test Suite " in line or "Executed " in line or BUILD.match(line):
                lines.append(line)
    data = report(lines, proc.returncode)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a") as out:
        print(f"Ran {data['total']} tests. {len(data['failed'])} failing tests.", file=out)
        print(timings(lines), file=out)
        for name in data["failed"]:
            print(f"- `{name}`", file=out)
    require_success(data)


if __name__ == "__main__":
    run()
