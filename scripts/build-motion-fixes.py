#!/usr/bin/env python3
"""Create a 3-column 0.25x replay of the original eight motion issues.

Each column is sampled at the same offset from capture start. Input files
are 60 Hz side-by-side comparison videos, the right half being the app.
The focused Rename and Stop clips from the original audit are optional.
"""
import argparse
from contextlib import ExitStack
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
import subprocess as sp

import numpy as np
from PIL import Image, ImageDraw, ImageFont

FRAMES = 45
W, H = 1920, 1080
CELLS = [344, 960, 1576]
CELL_W, CELL_H = 592, 580


@dataclass(frozen=True)
class Shot:
    name: str
    start: int
    header: int
    crop_x: int
    crop_y: int
    bottom: int
    title: str
    caption: str


SHOTS = [
    Shot("Dialog Rename", 36, 44, 0, 0, 0, "重命名弹窗",
         "输入框文字跟随面板一起淡入和放大。"),
    Shot("Dropdown Menu", 242, 44, 86, 0, 0, "拉伸菜单",
         "观察面板展开时，分隔线和最后一行文字出现的顺序。"),
    Shot("Confirmation", 2 * 498 + 341, 52, 0, 0, 0, "深色滑动确认",
         "观察回弹中的图标、橙色倒影和玻璃边缘。"),
    Shot("Action Button", 34, 52, 135, 0, 0, "部署按钮",
         "对比点击后文字淡出的时刻，以及按钮怎样从两端向内收窄。"),
    Shot("Sweep", 80, 52, 194, 38, 38, "支付成功",
         "观察波峰经过时，文字怎样从模糊变清晰，背景网格怎样弯曲。"),
    Shot("Carousel Horizontal", 333, 44, 0, 0, 0, "横向轮播",
         "观察快滑时的标题、两侧卡片的弯曲和透明度。"),
    Shot("Badge", 16, 48, 0, 0, 0, "流动徽章",
         "下半部分放大了徽章。观察文字穿过两端时的折射和橙色底光。"),
    Shot("Button Scrim", 163, 44, 0, 0, 0, "彩色背景按钮",
         "观察按钮边缘的高光、彩色背景的透光和标题的换行。"),
]


@lru_cache(None)
def font(key, size):
    name = {"cn": "STHeiti Medium.ttc", "body": "STHeiti Light.ttc",
            "en": "Supplemental/Arial Bold.ttf", "mono": "SFNSMono.ttf"}[key]
    return ImageFont.truetype("/System/Library/Fonts/" + name, size)


def layout(i, shot):
    image = Image.new("RGB", (W, H), "#101319")
    draw = ImageDraw.Draw(image)
    ink, muted, green = "#f2f5fb", "#a8b7ca", "#8ee6ca"

    def put(x, y, text, face, size, color=ink, anchor="lm"):
        draw.text((x, y), text, font=font(face, size), fill=color, anchor=anchor)

    for j in range(len(SHOTS)):
        x = 48 + 230 * j
        draw.rectangle((x, 36, x + 213, 41), fill=green if j < i else "#384357")
    put(48, 108, f"{i + 1:02d} / {len(SHOTS):02d}", "mono", 26, green)
    put(216, 102, shot.title, "cn", 46)
    put(245 + len(shot.title) * 46, 107, shot.name, "en", 31, muted)
    put(1872, 107, "0.25×", "mono", 31, green, "rm")
    for j, text in enumerate(["React  参考", "Loom  修复前", "Loom  修复后"]):
        x = CELLS[j]
        put(x, 206, text, "cn", 32, green if j == 2 else ink, "mm")
        draw.rounded_rectangle((x - CELL_W // 2, 254, x + CELL_W // 2 - 1,
                                254 + CELL_H - 1), radius=12, fill="#181e28")
    put(960, 924, shot.caption, "cn", 36, ink, "mm")
    put(960, 994, "三栏按录屏时间同步慢放，保留实际响应时差。", "body", 25, muted, "mm")
    return np.asarray(image).copy()


def geometry(source):
    meta = sp.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
                           "-show_entries", "stream=width,height,r_frame_rate",
                           "-of", "csv=p=0", source]).split(b",")
    if meta[-1].strip() != b"60/1":
        raise ValueError(f"Expected 60 fps for {source}")
    return int(meta[0]) // 2, int(meta[1])


def pipe(stack, file, view, start, header, shot, size):
    width, height = geometry(file)
    w = width - 2 * shot.crop_x
    h = height - header - shot.crop_y - shot.bottom
    x, y = view * width + shot.crop_x, header + shot.crop_y
    # The older stretch recording spans -196…304 around its trigger.
    # Match the current -142…234 crop without scaling the two differently.
    if shot.name == "Dropdown Menu" and height-header == 500:
        y += 54
        h = 376
    filters = f"crop={w}:{h}:{x}:{y}:exact=1,scale={size[0]}:{size[1]}:flags=lanczos"
    return stack.enter_context(sp.Popen([
        "ffmpeg", "-v", "error", "-threads", "2", "-ss", str(start / 60), "-i", file,
        "-vf", filters, "-frames:v", str(FRAMES), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"
    ], stdout=sp.PIPE))


def render(encoder, options, i, shot):
    file = shot.name + " Comparison.mp4"
    current, previous = options.after / file, options.before / file
    offset, header = shot.start, shot.header
    if options.audit and shot.name == "Dialog Rename":
        previous = options.audit / "Rename.mp4"
    if options.audit and shot.name == "Confirmation":
        previous, offset, header = options.audit / "Stop.mp4", 341, 44
    width, height = geometry(current)
    vw = width - 2 * shot.crop_x
    vh = 376 if shot.name == "Dropdown Menu" else height - shot.header - shot.crop_y - shot.bottom
    scale = min(CELL_W / vw, CELL_H / vh)
    size = (2 * round(vw * scale / 2), 2 * round(vh * scale / 2))
    w, h = size
    image = layout(i, shot)
    sy = 254 + (CELL_H - h) // 2
    with ExitStack() as stack:
        pipes = [pipe(stack, current, 0, shot.start, shot.header, shot, size),
                 pipe(stack, previous, 1, offset, header, shot, size),
                 pipe(stack, current, 1, shot.start, shot.header, shot, size)]
        for j in range(FRAMES):
            for center, process in zip(CELLS, pipes):
                data = process.stdout.read(w * h * 3)
                if len(data) != w * h * 3:
                    raise RuntimeError(f"{shot.name} ended at frame {j}")
                sx = center - w // 2
                image[sy:sy+h, sx:sx+w] = np.frombuffer(data, np.uint8).reshape(h, w, 3)
            x = 48 + i * 230
            image[36:42, x:x+round(214 * (j + 1) / FRAMES)] = (142, 230, 202)
            # 60 source frames per second, each repeated twice at 30 fps.
            encoder.stdin.write(image.tobytes() * 2)
        for process in pipes:
            if process.wait():
                raise RuntimeError(f"Cannot decode {shot.name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path, help="Prior comparison movies")
    parser.add_argument("after", type=Path, help="Current comparison movies")
    parser.add_argument("--audit", type=Path, help="Original Rename.mp4 and Stop.mp4")
    parser.add_argument("--output", type=Path)
    options = parser.parse_args()
    target = options.output or options.after / "Motion Fixes.mp4"
    with sp.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24",
                   "-s", f"{W}x{H}", "-r", "30", "-i", "-", "-an", "-c:v", "libx264",
                   "-crf", "14", "-pix_fmt", "yuv420p", "-preset", "veryfast",
                   "-movflags", "+faststart", target], stdin=sp.PIPE) as encoder:
        for i, shot in enumerate(SHOTS):
            render(encoder, options, i, shot)
            print(shot.name, flush=True)
    if encoder.returncode:
        raise RuntimeError("Cannot encode the motion review")


if __name__ == "__main__":
    main()
