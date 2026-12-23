#!/usr/bin/env python3
"""Check a packaged gallery deployment recorded with verify-launch --deploy.

Test the original decoded pixels at every presentation time. Only the optional
side-by-side replay crops, magnifies and resamples the two recordings.
"""
import argparse
import csv
from pathlib import Path
import runpy
import subprocess

import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).parent
read = runpy.run_path(str(HERE / "compare-controls.py"))["read"]
read.__globals__.update(W=360, H=200)
font = runpy.run_path(str(HERE / "build-motion-fixes.py"))["font"]


def examine(movie, version):
    # verify-launch rejects a different gallery position before pressing.
    times, frames = read(movie, (548, 431))
    # Locate the visible rebound from the left shoulder. Check the last
    # quarter second of pending and the full 4.18 s wave even on a cold start.
    red = frames[:, 84:117, 117:145, 0].mean(axis=(1, 2))
    rest = np.median(red[(times >= 1.95) & (times < 2.25)])
    change = np.flatnonzero((times > 2.25) & (times < 3.5) & (red > rest + 18))
    if not len(change):
        raise ValueError(f"No pending-to-success change in {movie}")
    anchor = float(times[change[0]])
    start, end = anchor - .25, anchor + 4.18
    active = (times >= start) & (times < end)
    stamps = times[active]
    if len(stamps) < 100 or stamps[0] > start + .1 or stamps[-1] < end - .1 or np.max(np.diff(stamps)) > .15:
        raise ValueError(f"Insufficient coverage of the success animation in {movie}")

    # A 96 x 33 rectangle lies wholly inside the glass. Even on a row
    # through the white letters at least a quarter of the row is blue.
    core = frames[active, 84:117, 132:228].astype(np.int16)
    blue = core[..., 2] - core[..., 0]
    gaps = np.any(np.quantile(blue, .75, axis=2) < 40, axis=1)
    # Check long edges above and below the lettering independently.
    changes = np.abs(np.median(np.diff(core[..., 0], axis=1), axis=2))
    edge = np.maximum(changes[:, :7].max(axis=1), changes[:, 24:].max(axis=1))
    bad = gaps | (edge >= 32)

    result = dict(version=version, start_s=round(start, 4), end_s=round(end, 4), frames=len(stamps),
                  gaps=int(gaps.sum()), sharp_edges=int((edge >= 32).sum()),
                  affected_frames=int(bad.sum()), max_row_step=float(edge.max()),
                  first_affected_s=round(float(stamps[bad][0]), 4) if bad.any() else "",
                  last_affected_s=round(float(stamps[bad][-1]), 4) if bad.any() else "",
                  replay_anchor_s=round(anchor, 4))
    print(result)
    return result, times - anchor, frames


def replay(columns, output):
    paper, ink, muted, mint = "#101319", "#f3f6fc", "#adbbce", "#8ee6ca"
    base = Image.new("RGB", (1920, 1080), paper)
    pen = ImageDraw.Draw(base)
    pen.text((48, 63), "首页部署按钮", font=font("cn", 46), fill=ink, anchor="lm")
    pen.text((347, 66), "Action Button", font=font("en", 32), fill=muted, anchor="lm")
    for x, label, color in [(48, "修复前", ink), (972, "修复后", mint)]:
        pen.text((x, 147), label, font=font("cn", 34), fill=color, anchor="lm")
    pen.text((48, 1029), "上排为首页卡片，下排放大玻璃边缘。两段录屏按部署成功时的按钮回弹对齐。",
             font=font("body", 27), fill=muted, anchor="lm")

    # Both columns use identical, unmodified crops. Replay the entire
    # transition first, then slow down just the interval around the seam.
    fps = 60
    shots = [(-1.7, 1.3, 1, "原速"), (-.25, 1.0, .25, "慢放")]
    command = ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-s", "1920x1080",
               "-pix_fmt", "rgb24", "-r", str(fps), "-i", "-", "-c:v", "libx264", "-crf", "14",
               "-pix_fmt", "yuv420p", "-preset", "veryfast", "-movflags", "+faststart", output]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as process:
        for start, end, rate, title in shots:
            template = base.copy()
            pen = ImageDraw.Draw(template)
            pen.text((1872, 63), f"{title}   {rate:g}×", font=font("cn", 35), fill=mint, anchor="rm")
            count = round((end - start) * fps / rate)
            for i in range(count):
                image = template.copy()
                draw = ImageDraw.Draw(image)
                t = start + i * rate / fps
                for x, (_, times, frames) in zip([48, 972], columns):
                    frame = Image.fromarray(frames[max(0, np.searchsorted(times, t, side="right") - 1)])
                    for region, y, h in [((0, 20, 360, 200), 184, 450), ((80, 64, 280, 136), 650, 324)]:
                        crop = frame.crop(region).resize((900, h), Image.Resampling.LANCZOS)
                        image.paste(crop, (x, y))
                draw.rectangle((1512, 1027, 1872, 1032), fill="#354055")
                draw.rectangle((1512, 1027, 1512 + round(360 * (i + 1) / count), 1032), fill=mint)
                process.stdin.write(image.tobytes())
    if process.returncode:
        raise RuntimeError("Could not encode the comparison")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("movie", type=Path)
    parser.add_argument("--before", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    columns = [examine(args.before, "before")] if args.before else []
    columns.append(examine(args.movie, "after" if args.before else "candidate"))
    if args.out:
        args.out.mkdir(parents=True, exist_ok=True)
        with (args.out / "Deployment Seam.csv").open("w", newline="") as dest:
            writer = csv.DictWriter(dest, fieldnames=columns[0][0].keys())
            writer.writeheader()
            writer.writerows(column[0] for column in columns)
        if args.before:
            replay(columns, args.out / "Deployment Seam.mp4")
    if columns[-1][0]["affected_frames"]:
        raise SystemExit("A horizontal gap or sharp edge crossed the deployment button")
