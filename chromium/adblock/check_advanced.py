"""Offline smoke test and matched-cost comparison for the release adapter on macOS."""

import ctypes as c
import json
import os
import resource
import statistics
import sys
import tempfile
import time
from pathlib import Path


def measure(operation, expected):
    for _ in range(100):
        if operation() != expected:
            raise RuntimeError("Unexpected fixture decision")
    before = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    times = []
    for _ in range(2000):
        start = time.perf_counter_ns()
        result = operation()
        times.append(time.perf_counter_ns() - start)
        if result != expected:
            raise RuntimeError("Unstable fixture decision")
    return {
        "median_ns": statistics.median(times),
        "p95_ns": sorted(times)[1899],
        "peak_rss_growth_bytes": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss - before,
    }


def main(path):
    if sys.platform != "darwin":
        raise RuntimeError("This probe reports macOS RSS units")
    lib = c.CDLL(str(Path(path).resolve(strict=True)))
    lib.aven_adblock_initialize()
    normal = lib.lorica_matches
    aliases = lib.lorica_aliases
    normal.argtypes = [c.c_char_p] * 4 + [c.c_bool] * 2
    aliases.argtypes = [c.c_char_p] * 5 + [c.c_bool] * 2 + [c.POINTER(c.c_char_p), c.c_size_t]
    normal.restype = aliases.restype = c.c_uint8
    page = b"https://example.org/"
    target = b"https://static.example.org/analytics.js"
    context = (page, b"script", b"GET", True, True)

    def baseline():
        return normal(target, *context)

    results = {"ordinary": measure(baseline, 0)}
    # All cases use the same path, initiator and list revision. Never resolve these names.
    for label, answer, expected in (
        ("shared", [b"shared.cdn.test"], 0),
        ("matched", [b"shared.cdn.test", b"www.google-analytics.com"], 2),
        ("shared_after_match", [b"shared.cdn.test"], 0),
        ("bound", [f"cdn{i}.example.net".encode() for i in range(7)], 0),
    ):
        names = (c.c_char_p * (len(answer) + 1))(b"static.example.org", *answer)

        def check(names=names):
            return baseline() or aliases(target, page, *context, names, len(names))

        results[label] = measure(check, expected)
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as home:
        os.environ["HOME"] = home
        main(sys.argv[1])
