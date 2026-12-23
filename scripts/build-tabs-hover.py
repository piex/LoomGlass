#!/usr/bin/env python3
"""Compare Year hover and cross-axis cancellation on three unshifted capture clocks."""
import argparse
from pathlib import Path
import runpy
import subprocess as sp

import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).parent
font = runpy.run_path(str(HERE / "build-motion-fixes.py"))["font"]
controls = runpy.run_path(str(HERE / "compare-controls.py"))
read = controls["read"]
read.__globals__.update(W=384, H=256)
INK, MUTED, MINT = "#f2f5fb", "#a8b7ca", "#8ee6ca"
FPS = 60
# One second from each gesture at 1/4 speed. Preserve every original PTS.
SHOTS = [
    (.30, "悬停变色", "观察第一次移入时，Year 从灰色逐渐变深的过程。",
     [(.605,"移入 Year"), (.650,"按下 Year"), (.725,"松手"), (.895,"移入 Day"), (.94,"按下 Day"), (1.015,"松手")]),
    (1.90, "拖出取消", "指针移出后、松手前，Year 应恢复灰色。Day 仍是选中项。",
     [(2.105,"移入 Year"), (2.15,"按住 Year"), (2.48,"移出，仍按住"), (2.61,"松手")]),
]


def timeline(file, web=False, current=True):
    pts, frames = read(file, (720,548) if web else (736,460))
    if pts[0] > .30 or pts[-1] < 2.90:
        raise ValueError(f"Short Tabs recording at {file}")
    # Check the same text pixels as the full motion report. The previous app
    # received the pointer move but retained the highlight until mouseUp.
    if current:
        controls["tab_year_ink"]("tabs-basic", pts, frames)
    else:
        values = np.quantile(frames[:,186:202,278:319].mean(3), .045, axis=(1,2))
        rest, held, outside = values[np.searchsorted(pts, [2,2.35,2.58], side="right") - 1]
        if rest - max(held, outside) < 30:
            raise ValueError("Need the original held highlight with a real hover event")
    return pts, frames


def build(reference, previous, latest, out):
    data = [timeline(reference, web=True), timeline(previous, current=False), timeline(latest)]
    base = Image.new("RGB", (1920,1080), "#101319")
    draw = ImageDraw.Draw(base)
    draw.text((1860,84), "0.25×", font=font("mono",36), fill=MINT, anchor="rm")
    draw.text((960,84), "上排显示完整控件，下排放大 Year 标签", font=font("body",29), fill=MUTED, anchor="mm")
    for i, title in enumerate(("React  参考","Loom  修复前","Loom  修复后")):
        draw.text((340+i*620,189), title, font=font("cn",36), fill=MINT if i==2 else INK, anchor="mm")
    cmd = ["ffmpeg","-v","error","-y","-f","rawvideo","-pix_fmt","rgb24","-s","1920x1080",
           "-r",str(FPS),"-i","-","-an","-c:v","libx264","-threads","3","-preset","veryfast",
           "-crf","14","-pix_fmt","yuv420p","-movflags","+faststart",str(out)]
    with sp.Popen(cmd, stdin=sp.PIPE) as encoder:
        for number,(start,title,note,actions) in enumerate(SHOTS,1):
            board = base.copy()
            pen = ImageDraw.Draw(board)
            pen.text((60,84), f"0{number}    {title}", font=font("cn",48), fill=INK, anchor="lm")
            pen.text((60,1007), note, font=font("body",32), fill=INK, anchor="lm")
            for frame in range(4*FPS):
                t = start + frame/(4*FPS)
                canvas = board.copy()
                pen = ImageDraw.Draw(canvas)
                for i,(pts,frames) in enumerate(data):
                    sample = np.searchsorted(pts, t, side="right") - 1
                    pixels = frames[sample]
                    track = Image.fromarray(pixels[138:250,17:367])
                    detail = Image.fromarray(pixels[160:228,243:355])
                    x = 60 + 620*i
                    canvas.paste(track.resize((560,179), Image.Resampling.BICUBIC), (x,246))
                    canvas.paste(detail.resize((560,340), Image.Resampling.BICUBIC), (x,454))
                phase = next((text for at,text in reversed(actions) if at <= t), "等待移入")
                pen.text((60,874), "预定手势   " + phase, font=font("body",32), fill=INK, anchor="lm")
                pen.text((1860,874), f"{t:.3f} s", font=font("mono",33), fill=MINT, anchor="rm")
                pen.rectangle((60,932,1860,937),fill="#344052")
                pen.rectangle((60,932,60+round(1800*(t-start)),937),fill=MINT)
                encoder.stdin.write(canvas.tobytes())
        encoder.stdin.close()
    if encoder.returncode:
        raise RuntimeError("Failed to encode Tabs replay")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for entry in ["reference","previous","latest","out"]:
        parser.add_argument(entry,type=Path)
    build(**vars(parser.parse_args()))
