#!/usr/bin/env python3
"""Compare the same non-key AppKit selections on both sides of a theme fix."""
import argparse
import csv
from pathlib import Path
import runpy
import subprocess as sp

import numpy as np
from PIL import Image, ImageDraw

HERE = Path(__file__).parent
font = runpy.run_path(str(HERE / "build-motion-fixes.py"))["font"]
read = runpy.run_path(str(HERE / "compare-controls.py"))["read"]
read.__globals__.update(W=488, H=268)
FPS = 60
TIMES = 8.9 + np.arange(6*FPS)/FPS
INK, MUTED, MINT = "#f2f5fb", "#a8b7ca", "#8ee6ca"


def sample(path, version, report):
    pts, frames = read(path, (720, 460))
    if pts[0] > TIMES[0] or pts[-1] < 14:
        raise ValueError(f"Incomplete rename window capture at {path}")
    # A non-key field uses the system's inactive selection fill. Read the
    # first 65 px of the actual selected words, away from the caret and emoji.
    for text, start in [("Summer launch", 9.5), ("发布计划", 12.4)]:
        for time in [start, start+.08, start+.16]:
            i = np.searchsorted(pts, time, side="right")-1
            rgb = frames[i,128:139,58:123]
            lo, hi = np.percentile(rgb @ [.2126,.7152,.0722], [10,90])
            span = hi-lo
            report.append([version,text,round(time,2),pts[i],round(lo,2),round(hi,2),round(span,2)])
            if version == "current" and span < 80:
                raise ValueError(f"Low contrast or missing selection for {text} at {pts[i]} s")
    return frames, np.searchsorted(pts, TIMES, side="right")-1


def build(previous, out):
    report = [["build","selected_text","time_s","window_pts","luma_p10","luma_p90","luma_span"]]
    before = sample(previous, "before", report)
    after = sample(out / "Rename Window.mp4", "current", report)
    with (out / "Rename Selection.csv").open("w", newline="") as file:
        csv.writer(file).writerows(report)
    base = Image.new("RGB", (1920,1080), "#101319")
    draw = ImageDraw.Draw(base)
    draw.text((60,66), "深色模式下的文本选区", font=font("cn",46), fill=INK, anchor="lm")
    draw.text((1860,66), "AppKit  ·  后台窗口  ·  原速", font=font("body",32), fill=MUTED, anchor="rm")
    for x, title in [(60,"修复前"), (980,"修复后")]:
        draw.text((x,144), title, font=font("cn",32), fill=MINT if x==980 else INK, anchor="lm")
        draw.text((x,708), "输入框局部  ×4", font=font("body",26), fill=MUTED, anchor="lm")
    draw.text((60,1004), "回车保存中文和表情，再次编辑时按 Esc 取消。", font=font("body",31), fill=INK, anchor="lm")
    cmd = ["ffmpeg","-v","error","-y","-f","rawvideo","-pix_fmt","rgb24","-s","1920x1080",
           "-r",str(FPS),"-i","-","-an","-c:v","libx264","-threads","3","-preset","veryfast",
           "-crf","15","-pix_fmt","yuv420p","-movflags","+faststart",str(out / "Rename Selection.mp4")]
    with sp.Popen(cmd, stdin=sp.PIPE) as encoder:
        for i,time in enumerate(TIMES):
            page = base.copy()
            pen = ImageDraw.Draw(page)
            for x,(frames,index) in [(60,before), (980,after)]:
                panel = Image.fromarray(frames[index[i]])
                page.paste(panel.resize((880,484),Image.Resampling.LANCZOS), (x,182))
                detail = panel.crop((30,112,250,156))
                page.paste(detail.resize((880,176),Image.Resampling.LANCZOS), (x,744))
            pen.rectangle((60,952,1860,956),fill="#334155")
            pen.rectangle((60,952,60+round(1800*(i+1)/len(TIMES)),956),fill=MINT)
            pen.text((1860,1004),f"{time:.2f} s",font=font("mono",29),fill=MINT,anchor="rm")
            encoder.stdin.write(page.tobytes())
    if encoder.returncode:
        raise RuntimeError("Failed to encode the selection replay")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("previous",type=Path,help="Prior non-key Rename Window MP4")
    parser.add_argument("out",type=Path,help="Review with the latest Rename Window MP4")
    args = parser.parse_args()
    build(args.previous,args.out)
