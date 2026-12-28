"""Summarize complete InteractionBench batches. CSV input is nanoseconds, output is milliseconds."""

import csv
import sys
from collections import defaultdict
from statistics import median


def samples(lines):
    groups = defaultdict(list)
    batch = []
    for row in csv.reader(lines):
        lane, action, tabs, index, ready, first, settled = row
        scenario = lane, action, tabs
        if action not in ("switch", "query") or tabs not in ("12", "500") or int(ready) <= 0:
            raise ValueError("Invalid scenario or time")
        if not batch:
            current = scenario
        if scenario != current or int(index) != len(batch):
            raise ValueError("Expected an uninterrupted batch with iterations 0 through 20")
        if lane == "native" and not first and not settled:
            batch.append({"work": int(ready)})
        elif lane == "guest" and int(ready) <= int(first) <= int(settled):
            batch.append({"visible": int(first), "settled": int(settled)})
        else:
            raise ValueError("Invalid lane or observation order")
        if len(batch) == 21:
            for metric, cold in batch[0].items():
                groups[(*scenario, metric, "cold")].append([cold])
                groups[(*scenario, metric, "warm")].append([item[metric] for item in batch[1:]])
            batch = []
    if batch or not groups:
        raise ValueError("Incomplete benchmark input")
    return groups


def summarize(batches):
    if len(batches) < 5:
        raise ValueError("Collect at least five independent processes per scenario")
    centers = [median(batch) for batch in batches]
    baseline = median(centers)
    deviations = [abs(value - baseline) for value in centers]
    allowance = max(max(deviations), 3 * 1.4826 * median(deviations))
    return baseline / 1e6, allowance / 1e6, (baseline + allowance) / 1e6


def report(lines):
    groups = samples(lines)
    if len({key[:3] for key in groups}) != 8:
        raise ValueError("Expected both workloads and both sizes on native and guest")
    return [
        [*key, len(batches), *(f"{value:.3f}" for value in summarize(batches))]
        for key, batches in sorted(groups.items())
    ]


if __name__ == "__main__":
    rows = report(sys.stdin)
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["lane", "action", "tabs", "metric", "phase", "runs", "median_ms", "noise_ms", "alert_ms"])
    writer.writerows(rows)
