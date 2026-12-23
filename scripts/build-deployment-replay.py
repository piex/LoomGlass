#!/usr/bin/env python3
"""Play React and the first run of each native deployment batch at real speed."""
import argparse
import csv
import json
from pathlib import Path
import runpy
import subprocess as sp

import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).parent
style = runpy.run_path(str(HERE / "build-motion-fixes.py"))
font, centers = style["font"], style["CELLS"]
read = runpy.run_path(str(HERE / "compare-controls.py"))["read"]
width, height, fps, seconds = 568, 248, 60, 7
read.__globals__.update(W=width, H=height)
ink, muted, mint = "#f2f5fb", "#a8b7ca", "#8ee6ca"


def column(base, title, *, react=False, report=None):
    trace = json.loads(base.with_name(base.name + "-wave.json").read_text())
    phases = ["idle", "pending", "success"] if react else [0, 1, 2]
    key = "state" if react else "phase"
    events = [next(float(r["ms"]) for r in trace if r[key] == state) for state in phases[1:]]
    if report:
        expected = [float(report[k]) for k in ("pending_ms", "success_ms")]
        if not np.allclose(events, expected, atol=0.02):
            raise ValueError(f"Deployment trace disagrees with timing report for {base}")
    # Both app windows are centered on the control. Chrome includes an 87 px toolbar.
    cx, cy = round(trace[0]["x"]), round(trace[0]["y"]) + 22 + (87 if react else 0)
    pts, video = read(base.with_suffix(".mp4"), (cx, cy))
    if pts[-1] < seconds - 1 / fps:
        raise ValueError(f"Incomplete run at {base}")
    # Keep a frame on screen until its successor arrives, including through stalls.
    indices = np.maximum(0, np.searchsorted(pts, np.arange(seconds * fps) / fps, side="right") - 1)
    return title, events, video, indices


def native(folder, app, title, report):
    with (app / report).open(newline="") as f:
        rows = list(csv.DictReader(f))
    if len(rows) != 14:
        raise ValueError(f"Need all 14 trials in {report}")
    return column(folder / rows[0]["recording"], title, report=rows[0])


def build(old, raw, out):
    data = [column(raw / "retina-action-button-basic", "React  参考", react=True),
            native(old, out, "Loom  修复前", "Deployment Runs Before.csv"),
            native(raw, out, "Loom  修复后", "Deployment Runs.csv")]
    base = Image.new("RGB", (1920, 1080), "#101319")
    pen = ImageDraw.Draw(base)
    pen.text((48, 90), "首次部署的响应与波纹", font=font("cn", 48), fill=ink, anchor="lm")
    pen.text((960, 90), "上排显示完整动作，下排放大 2 倍", font=font("body", 28), fill=muted, anchor="mm")
    pen.text((1872, 90), "1.00×", font=font("mono", 34), fill=mint, anchor="rm")
    for i, (title, events, _, _) in enumerate(data):
        x = centers[i]
        pen.text((x, 194), title, font=font("cn", 34), fill=mint if i == 2 else ink, anchor="mm")
        for j, (label, value) in enumerate(zip(["进入等待", "显示成功"], events)):
            y = 747 + j * 62
            pen.text((x-250, y), label, font=font("body", 29), fill=muted, anchor="lm")
            pen.text((x+250, y), f"{value / 1000:.3f} s", font=font("mono", 30), fill=ink, anchor="rm")
    pen.text((48, 1007), "两组原生录像均取连续 14 次测试中的第 1 次。三栏从录制开始同步播放，保留停顿。",
             font=font("body", 27), fill=muted, anchor="lm")
    with sp.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-s", "1920x1080",
                   "-pix_fmt", "rgb24", "-r", str(fps), "-i", "-", "-c:v", "libx264", "-crf", "15",
                   "-pix_fmt", "yuv420p", "-preset", "veryfast", "-movflags", "+faststart",
                   out / "Deployment Replay.mp4"], stdin=sp.PIPE) as process:
        for frame in range(fps * seconds):
            image = base.copy()
            draw = ImageDraw.Draw(image)
            draw.rectangle((48, 910, 1620, 915), fill="#384357")
            draw.rectangle((48, 910, 48 + round(1572 * (frame+1) / (fps * seconds)), 915), fill=mint)
            draw.text((1872, 913), f"{frame / fps:.2f} s", font=font("mono", 34), fill=mint, anchor="rm")
            for x, (_, events, video, indices) in zip(centers, data):
                current = Image.fromarray(video[indices[frame]])
                image.paste(current, (x - width//2, 244))
                cx, cy = width//2, height//2 - 22
                detail = current.crop((cx-142, cy-40, cx+142, cy+40))
                image.paste(detail.resize((width, 160), Image.Resampling.LANCZOS), (x-width//2, 510))
                for j, value in enumerate(events):
                    y = 747 + 62*j
                    color = mint if frame * 1000 >= fps * value else "#384357"
                    draw.ellipse((x-286, y-7, x-272, y+7), fill=color)
            process.stdin.write(image.tobytes())
    if process.returncode:
        raise RuntimeError("Failed to encode the deployment replay")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("old", "raw", "out"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    build(args.old, args.raw, args.out)
