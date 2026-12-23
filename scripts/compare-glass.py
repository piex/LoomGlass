#!/usr/bin/env python3
"""Audit paired benchmark-glass.sh --dense --trace runs and build a local report."""

import argparse
from collections import defaultdict
import csv
from hashlib import sha256
from importlib.util import module_from_spec, spec_from_file_location
import json
import math
from pathlib import Path
import shutil
import statistics

import numpy as np
from PIL import Image


ROOT = Path(__file__).resolve().parent
THEMES = ("light", "dark", "reduced")
SWEEP = "ActionInSweep"
SLIDE = "GlassSlideToConfirm"
CONTROLS = """GlassButton GlassActionButton GlassSwitch GlassCheckbox GlassSlider GlassCard
GlassBadge GlassTabs GlassButtonGroup GlassInput GlassSearch GlassSlideToConfirm GlassAccordion
GlassSelect GlassMenu GlassDropdownMenu GlassPopover GlassDialog GlassToast GlassSweep
GlassDateReel GlassCarousel""".split()
OTHER = [SWEEP, "SideSweep", "SliderDrag", "SwitchDrag",
         "spinner-1-1", "spinner-12-1", "spinner-12-12", "spinner-36-1"]
ALL = CONTROLS + OTHER


def check(value, message):
    if not value:
        raise ValueError(message)


def read(path):
    with path.open(encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def write(path, rows):
    with path.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def grouped(path):
    result = defaultdict(list)
    for r in read(path):
        result[r["component"]].append(r)
    check(set(result) == set(ALL), f"{path}: inconsistent scene list {set(result) ^ set(ALL)}")
    return result


def dist(values):
    s = sorted(float(t) for t in values)
    check(s and all(math.isfinite(x) and x >= 0 for x in s), "Invalid timing")
    return dict(n=len(s), p50=round(statistics.median(s), 3), p95=round(s[math.ceil(.95 * len(s))-1], 3),
                mean=round(statistics.mean(s), 3), maximum=round(s[-1], 3))


def timings(rows):
    return dict(**dist(r["cpu_us"] for r in rows),
                evaluations=sum(int(r["evaluations"]) for r in rows),
                flushes=sum(int(r["flushes"]) for r in rows))


def ticks(data):
    result = {}
    runs = set()
    for name, rows in data.items():
        last, count = int(rows[-1]["frame"]), int(rows[-1]["run"])
        expected = [(run, frame) for run in range(1, count+1) for frame in range(1, last+1)]
        check([(int(r["run"]), int(r["frame"])) for r in rows] == expected
              and all(r["mode"] == "light" for r in rows), f"{name}: unpaired sequence")
        result[name] = last
        runs.add(count)
    check(len(runs) == 1 and min(runs) > 0, "Inconsistent run counts")
    return result, min(runs)


def display(rows):
    periods = [float(r["period_ms"]) for r in rows]
    intervals = [float(r["interval_ms"]) for r in rows if r["interval_ms"]]
    rates = {int(round(float(r["native_hz"]))) for r in rows}
    check(len(rates) == 1 and min(periods) > 0 and intervals, "Missing display samples or changed display")
    return dict(hz=min(rates), interval=dist(intervals), callback=dist(r["callback_us"] for r in rows),
                late=sum(float(r["margin_ms"]) < 0 for r in rows),
                divided=sum(int(r["divisor"]) > 1 for r in rows),
                long=sum(float(r["interval_ms"]) > 1.5 * float(r["period_ms"]) for r in rows if r["interval_ms"]))


def trajectory(folder, mode, after):
    rows = read(folder / f"{SWEEP}-{mode}.csv")
    marks = [float(r["mark_progress"]) for r in read(folder / f"{SLIDE}-{mode}.csv")]
    check(len(marks) == 57 and marks[-1] == 1, f"{mode}: incomplete slide gesture")
    if mode == "reduced":
        check(not rows and marks == [0]*18 + [1]*39, "Reduced motion must snap on release and suppress the wave")
        return {"mark": marks}
    check([int(r["frame"]) for r in rows] == list(range(1, 251)), f"{mode}: incomplete sweep")
    # Compare the independently recorded body and mask uniforms at each tick.
    errors = {}
    error_frames = set()
    for column, mask in (("center_x", "mask_x"), ("center_y", "mask_y"),
                         ("radius_x", "mask_radius_x"), ("radius_y", "mask_radius_y")):
        values = [abs(float(r[column]) - float(r[mask])) for r in rows]
        check(all(math.isfinite(x) for x in values), "Non-finite uniform")
        errors[column] = round(max(values), 9)
        error_frames.update(int(r["frame"]) for r, x in zip(rows, values) if x > .0001)
    if after:
        check(not error_frames, f"{mode}: detached mask in frames {sorted(error_frames)}")
        check(marks[:19] == [0]*19 and 0 < marks[19] < 1 and marks == sorted(marks), "Discontinuous checkmark")
    return dict(samples=len(rows), errors=errors, error_frames=sorted(error_frames), mark=marks)


def movie(folder, dest):
    file = folder / f"{SWEEP}.mp4"
    if not file.exists():
        return None
    spec = spec_from_file_location("seam", ROOT / "check-glass-sweep.py")
    module = module_from_spec(spec)
    spec.loader.exec_module(module)
    result = module.examine(file, dest / "seam.csv")
    shutil.copyfile(file, dest / file.name)
    return result


def pair(key, paths, assets, saved):
    hashes = []
    for file in paths:
        digest = sha256(file.read_bytes()).hexdigest()
        hashes.append(digest)
        if digest not in saved:
            saved[digest] = f"{len(saved):04}.png"
            shutil.copyfile(file, assets / saved[digest])
    result = dict(file=key, before=hashes[0], after=hashes[1], pixels=0, total=0, max_channel=0, mae=0.0, box="")
    if hashes[0] != hashes[1]:
        a, b = [np.asarray(Image.open(file).convert("RGBA"), dtype=np.int16) for file in paths]
        check(a.shape == b.shape, f"{key}: changed image size")
        difference = np.abs(a-b)
        y, x = np.where(difference.any(axis=2))
        if len(x):
            result.update(pixels=len(x), total=int(np.prod(a.shape[:2])), max_channel=int(difference.max()),
                          mae=round(float(difference.mean()), 7),
                          box=f"{x.min()} {y.min()} {x.max()+1} {y.max()+1}")
    return result, [saved[h] for h in hashes]


def visuals(name, ticks, folders, assets, saved, audit, trajectories):
    grid = name.startswith("spinner-")
    modes = {}
    for mode in THEMES:
        indices = [0, 6, ticks] if mode == "reduced" else ([0, 10, 21] if grid else list(range(ticks+1)))
        frames = []
        changes = []
        for frame in indices:
            key = f"{name}-{mode}-{frame}.png"
            diff, images = pair(key, [f / key for f in folders], assets, saved)
            audit.append(diff)
            if diff["pixels"]:
                changes.append(frame)
                if name == SLIDE and mode != "reduced":
                    check(frame == 18 and trajectories[0][mode]["mark"][frame] == 1,
                          f"{key}: unexpected change outside release")
                elif name == SWEEP and mode != "reduced":
                    check(frame <= 60 and frame in trajectories[0][mode]["error_frames"] and
                          diff["pixels"] / diff["total"] < .05 and diff["mae"] < 1,
                          f"{key}: unexpected change in moving lens")
                else:
                    raise ValueError(f"{key}: unexpected changes in {diff['pixels']} pixels")
            frames.append([frame, *images, diff["pixels"]])
        if mode != "reduced":
            check(all(len({f[i] for f in frames}) > 1 for i in (1, 2)), f"{name}: frozen {mode} animation")
        elif name == "GlassButtonGroup":
            # Release at tick 15 changes the selected segment. The held
            # appearance is already stationary before that discrete write.
            check(frames[0][1:] == frames[1][1:] != frames[2][1:], "Unexpected segment release")
        elif name not in {SWEEP, SLIDE, "SliderDrag", "SwitchDrag"}:
            check(frames[1][1:] == frames[2][1:], f"{name}: motion persisted in reduced mode")
        modes[mode] = dict(frames=frames, changed=changes)
    return modes

def compare(folders, out):
    raw = [grouped(f / "frames.csv") for f in folders]
    sizes, runs = ticks(raw[0])
    check((sizes, runs) == ticks(raw[1]), "Unpaired frame count or runs")
    traces = [{theme: trajectory(root, theme, i == 1) for theme in THEMES} for i, root in enumerate(folders)]
    assets = out / "frames"
    assets.mkdir(parents=True, exist_ok=True)
    movies, clocks = [], {}
    for i, (label, folder) in enumerate(zip(["before", "after"], folders)):
        dest = out / label
        dest.mkdir(exist_ok=True)
        for file in folder.glob("*.csv"):
            shutil.copyfile(file, dest / file.name)
        movies.append(movie(folder, dest))
        for path in sorted(folder.glob("display*.csv")):
            clock = grouped(path)
            stats = {name: display(clock[name]) for name in ALL}
            check(all(v["callback"]["n"] >= 6 for v in stats.values()), "Insufficient callbacks")
            stats["all"] = display(sum((clock[k] for k in ALL), []))
            key = str(stats["all"]["hz"])
            check(i == len(clocks.get(key, [])), f"Unpaired live recording at {key} Hz")
            clocks.setdefault(key, []).append(stats)
    check(all(len(c) == 2 for c in clocks.values()), "Missing matched live data")
    check(bool(movies[0]) == bool(movies[1]), "Missing matched recording")
    saved, audit, scenes, table, live = {}, [], [], [], []
    for hz, pair_data in clocks.items():
        for name in ["all", *ALL]:
            for label, group in zip(["before", "after"], pair_data):
                stat = group[name]
                live.append(dict(rate_hz=hz, component=name, version=label, callbacks=stat["callback"]["n"],
                                 p50_us=stat["callback"]["p50"], p95_us=stat["callback"]["p95"],
                                 p50_ms_interval=stat["interval"]["p50"], p95_ms_interval=stat["interval"]["p95"],
                                 long_intervals=stat["long"], after_target=stat["late"], divided=stat["divided"]))
    for name in ALL:
        times = [timings(d[name]) for d in raw]
        visuals_data = visuals(name, sizes[name], folders, assets, saved, audit, traces)
        a, b = times
        changed = sum(len(mode["changed"]) for mode in visuals_data.values())
        tested = sum(len(mode["frames"]) for mode in visuals_data.values())
        grid = name.startswith("spinner-")
        if grid:
            check(b["evaluations"] == 0 and b["flushes"] == 0, f"{name}: spinner triggered evaluation/layout")
        table.append(dict(component=name, frames=a["n"], before_p50_us=a["p50"], after_p50_us=b["p50"],
                          before_p95_us=a["p95"], after_p95_us=b["p95"], before_mean_us=a["mean"], after_mean_us=b["mean"],
                          before_evals=a["evaluations"], after_evals=b["evaluations"],
                          before_flushes=a["flushes"], after_flushes=b["flushes"], images=tested, changed=changed))
        scenes.append(dict(name=name, component=name in CONTROLS, fps=120 if grid else 60, cpu=times,
                           tested=tested, changed=changed, modes=visuals_data))
    for folder in folders:
        check({p.name for p in folder.glob("*.png")} == {r["file"] for r in audit}, f"Unexpected images in {folder}")
    summary = dict(runs=runs, images=len(audit), changed=sum(r["pixels"] > 0 for r in audit),
                   different_hashes=sum(r["before"] != r["after"] for r in audit),
                   controls=len(CONTROLS), tests=len(ALL), scenes=scenes, clocks=clocks, trace=traces, movies=movies)
    for label, names in [("all", ALL), ("components", CONTROLS)]:
        summary[label] = [timings([r for name in names for r in data[name]]) for data in raw]
    check(summary["images"] == 4310, "Incomplete visual coverage")
    write(out / "summary.csv", table)
    write(out / "pixels.csv", audit)
    if live:
        write(out / "displays.csv", live)
    (out / "metrics.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    render(out, summary)
    print(f'{summary["tests"]} scenes × {runs} runs. {summary["images"]} pairs, {summary["changed"]} changed.')
    print("All frames", summary["all"])
    print("22 controls", summary["components"])


def render(out, data):
    template = (ROOT / "glass-review.html").read_text(encoding="utf-8")
    if not (out / "api.json").exists():
        template = template.replace('<a href="api.json">公开接口清单</a>', '')
    payload = json.dumps(data, separators=(",", ":"), allow_nan=False).replace("</", r"<\/")
    (out / "index.html").write_text(template.replace("__GLASS_DATA__", payload), encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    compare([args.before, args.after], args.out)
