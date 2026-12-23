#!/usr/bin/env python3
"""Compare two outputs of benchmark-glass.sh --updates using paired sample IDs."""
import csv
import math
from pathlib import Path
from statistics import mean, median
import sys


def read(folder):
    groups = {}
    with (Path(folder) / "updates.csv").open(newline="", encoding="utf-8") as stream:
        for row in csv.DictReader(stream):
            key = row["operation"], int(row["buttons"])
            index = int(row["run"]), int(row["sample"])
            samples = groups.setdefault(key, {})
            us = float(row["cpu_us"])
            if index in samples or not math.isfinite(us) or us < 0:
                raise ValueError(f"Invalid measurement {key} {index} in {folder}")
            samples[index] = us
    if not groups:
        raise ValueError(f"No measurements in {folder}")
    return groups


def compare(before, after):
    a, b = read(before), read(after)
    if a.keys() != b.keys():
        raise ValueError("Mismatched workloads")
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["operation", "buttons", "samples", "before_p50_us", "after_p50_us",
                     "p50_speedup", "before_p95_us", "after_p95_us", "before_mean_us", "after_mean_us"])
    for key in sorted(a, key=lambda k: (k[1], k[0])):
        if a[key].keys() != b[key].keys():
            raise ValueError(f"Mismatched samples for {key}")
        old, new = sorted(a[key].values()), sorted(b[key].values())
        p95 = math.ceil(0.95 * len(old)) - 1
        ratio = median(old) / median(new) if median(new) else None
        writer.writerow([*key, len(old), round(median(old), 3), round(median(new), 3),
                         round(ratio, 2) if ratio is not None else "", round(old[p95], 3), round(new[p95], 3),
                         round(mean(old), 3), round(mean(new), 3)])


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: compare-updates.py BEFORE_DIR AFTER_DIR")
    compare(*sys.argv[1:])
