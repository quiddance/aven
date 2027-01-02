"""Build the macOS release products and run the complete Swift suite."""

import os
import re
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from macos_private_space import check_private_space

CASE = re.compile(r"Test Case '-\[([\w.]+ \w+)\]' (passed|skipped|failed) \(")
TOTAL = re.compile(r"Executed (\d+) tests?, with (?:\d+ tests? skipped and )?(\d+) failures? \((\d+) unexpected\)")
BUILD = re.compile(r"^Build complete! \(([0-9.]+)s\)")
ELAPSED = re.compile(r" in [0-9.]+ \(([0-9.]+)\) seconds")
LISTED = re.compile(r"([\w.]+)/(\w+)")


def timings(lines):
    build = elapsed = "unknown"
    for line in lines:
        if match := BUILD.match(line):
            build = match[1] + " s"
        if TOTAL.search(line):
            match = ELAPSED.search(line)
            elapsed = match[1] + " s" if match else "unknown"
    return f"Swift test build — {build}. XCTest elapsed — {elapsed}."


def report(lines, code, *, expected=None):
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
    if expected is not None and results.keys() != expected:
        raise ValueError("Executed XCTest cases differ from the prepared test inventory")
    failures = sorted(name for name, outcome in results.items() if outcome == "failed")
    if code != int(bool(failures)) or bool(failures) != bool(final[1]):
        raise ValueError("Build, process or test summary error")
    skipped = sum(outcome == "skipped" for outcome in results.values())
    return dict(failed=failures, skipped=skipped, total=final[0], assertions=final[1], unexpected=final[2])


def require_success(data):
    if data["failed"] or data["assertions"] or data["unexpected"]:
        raise SystemExit("macOS tests failed. See the job summary for the failing cases.")


def build_products(scratch):
    durations = {}
    for product in ("AvenUI", "CustosGuardian"):
        start = time.monotonic()
        subprocess.run(["swift", "build", "-c", "release", "--scratch-path", scratch, "--product", product], check=True)
        durations[product] = time.monotonic() - start
    check_private_space(Path(scratch) / "release/libAvenUI.dylib")
    return durations


def prepare():
    # SwiftPM changes the product compiler flags for @testable. Keep both graphs independent.
    start = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="aven-products-") as scratch, ThreadPoolExecutor(max_workers=1) as pool:
        products = pool.submit(build_products, scratch)
        inventory = subprocess.run(
            ["swift", "test", "-c", "release", "list"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
        )
        expected = set()
        build = []
        for line in inventory.stdout.splitlines():
            if match := LISTED.fullmatch(line):
                expected.add(f"{match[1]} {match[2]}")
            else:
                print(line, flush=True)
                if BUILD.match(line):
                    build.append(line)
        inventory.check_returncode()
        if not expected:
            raise ValueError("SwiftPM did not discover any XCTest cases")
        durations = products.result()
        durations["Parallel preparation"] = time.monotonic() - start
        for name, duration in durations.items():
            print(f"{name} — {duration:.2f} s.", flush=True)
    return expected, build, durations


def run():
    expected, build, durations = prepare()
    lines = []
    with subprocess.Popen(
        ["swift", "test", "-c", "release", "--skip-build"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
    ) as proc:
        for line in proc.stdout:
            print(line, end="", flush=True)
            if "Test Case " in line or "Test Suite " in line or "Executed " in line or BUILD.match(line):
                lines.append(line)
    data = report(lines, proc.returncode, expected=expected)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a") as out:
        print(
            f"XCTest reported {data['total']} tests, {data['skipped']} skipped and {len(data['failed'])} failed.",
            file=out,
        )
        for name, duration in durations.items():
            print(f"\n{name} — {duration:.2f} s.", file=out)
        print("\n" + timings(build + lines), file=out)
        for name in data["failed"]:
            print(f"- `{name}`", file=out)
    require_success(data)


if __name__ == "__main__":
    if os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("Use a disposable GitHub runner for the unfiltered macOS suite")
    run()
