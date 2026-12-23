"""Compare Chrome and Loom 1440 x 920 viewport recordings in CSS points.

Decode the original frame timestamps before producing the 60 Hz comparison.
The probes use the panel face on a light stage and the lit rim in dark mode.
"""
import argparse
import csv
import json
from pathlib import Path
import subprocess

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def frames(path, x, y):
    info = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "stream=width,height:frame=best_effort_timestamp_time",
        "-of", "json", path]))
    if info["streams"][0]["width"] not in (1440, 1442):
        raise ValueError(f"Expected a 1440 point viewport at 1x in {path}")
    command = [
        "ffmpeg", "-v", "error", "-i", path, "-vf",
        f"crop=400:420:{x-200}:{y-180}:exact=1,settb=1/60,setpts=N",
        "-enc_time_base", "filter", "-fps_mode", "passthrough",
        "-pix_fmt", "rgb24", "-f", "rawvideo", "-"
    ]
    with subprocess.Popen(command, stdout=subprocess.PIPE) as video:
        for frame in info["frames"]:
            raw = video.stdout.read(400 * 420 * 3)
            rgb = np.frombuffer(raw, np.uint8).reshape(420, 400, 3)
            yield float(frame["best_effort_timestamp_time"]), rgb
    if video.returncode:
        raise RuntimeError(f"Decoding failed for {path}")


def crossing(t, size, window, edge, direction):
    """Interpolate between consecutive frames in the first open/close cycle."""
    inside = (t[:-1] >= window[0]) & (t[1:] <= window[1])
    passed = (size - edge) * direction
    indices = np.flatnonzero(inside & (passed[:-1] < 0) & (passed[1:] >= 0))
    if not indices.size:
        raise ValueError(f"No crossing at {edge}px in {window}")
    i = indices[0]
    fraction = -passed[i] / (passed[i+1] - passed[i])
    return t[i] + fraction * (t[i+1] - t[i])


def measure(path, x, y, popover, dark):
    rows = []
    for seconds, rgb in frames(path, x, y):
        red, green, blue = rgb.astype(np.int16).transpose(2, 0, 1)
        # A blue focus ring should not be painted during a pointer selection.
        blue_pixels = int(((blue - red > 28) & (blue - green > 10)).sum())
        if popover:
            # Measure across the middle, ignoring the rounded corners.
            line = np.median(green[150:210], axis=0)
            bright = np.flatnonzero(line > (39 if dark else 240))
            size = int(bright[-1] - bright[0] + 1) if bright.size else 0
        else:
            # Read the far edge in a text-free strip above the next example.
            line = np.median(green[228:398, 168:232], axis=1)
            # The page below the stage is also bright. Only the panel has
            # a continuous drop into a shadow just below the leading edge.
            bright = np.flatnonzero((line[:-6] > (39 if dark else 240)) & (line[:-6] - line[6:] >= 11))
            size = int(bright[-1] + 49) if bright.size else 0
        rows.append((seconds, size, blue_pixels))
    with path.with_suffix(".csv").open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["pts_seconds", "width_px" if popover else "bottom_from_trigger_px", "blue_pixels"])
        writer.writerows(rows)
    # Only sample the first opening. A different trigger width follows a choice.
    t, size, ring = np.array(rows).T
    opened = (t >= 0.72) & (t <= 1.65)
    settled = size[(t >= 1.42) & (t <= 1.65)]
    if not settled.size or np.median(settled) < (275 if popover else 200):
        raise ValueError(f"Could not find the first open panel in {path}")
    peak = size[opened].max()
    rest = np.median(settled)
    print(path.name, "peak", peak, "settled", rest, "max blue pixels", int(ring.max()))
    # The reference and app are separate, variable-rate recordings. Align the
    # first half-open shape using timestamps, without speeding up either clip.
    threshold = 215 if popover else 115
    low, high, closing_low = (170, 280, 210) if popover else (100, 195, 100)
    open_window, close_window = (0.72, 1.65), (1.70, 2.40)
    start = crossing(t, size, open_window, threshold, 1)
    rising = crossing(t, size, open_window, high, 1) - crossing(t, size, open_window, low, 1)
    falling = crossing(t, size, close_window, closing_low, -1) - crossing(t, size, close_window, high, -1)
    print(f"  {low} → {high} px in {rising*1000:.0f} ms, "
          f"{high} → {closing_low} px in {falling*1000:.0f} ms")
    metadata = path.with_suffix(".json")
    release = None
    if metadata.is_file():
        log = json.loads(metadata.read_text()).get("log", [])
        release = next((event["ms"] for event in log if event["name"] == "up"), None)
    raw = np.interp(0.735 + np.arange(22) / 60, t, size)
    return (start, np.interp(start + np.arange(22) / 60, t, size), raw, peak, rest,
            rising, falling, release, int(ring.max()))


def compare(folder, output, native, name, ref, include_dark, report):
    popover = name == "popover"
    title = name.title()
    command = ["ffmpeg", "-v", "error", "-y"]
    filters = []
    cases = [(dark, keyboard) for dark in ([False, True] if include_dark else [False]) for keyboard in [False, True]]
    for index, (dark, keyboard) in enumerate(cases):
        demo = name + ("-key" if keyboard else "") + ("-dark" if dark else "")
        # Keep the next example's heading outside the Select comparison.
        width = 512 if popover else 464
        header = Image.new("RGB", (width * 2, 48), "#17171b")
        draw = ImageDraw.Draw(header)
        font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 17)
        for x, text in [(144, "Reference  /  Chrome"), (width * 2 - 144, "Loom  /  macOS")]:
            draw.text((x, 24), text, fill="white", anchor="mm", font=font)
        draw.text((width, 24), title + ("  ·  Keyboard" if keyboard else "  ·  Pointer") + ("  ·  Dark" if dark else ""),
                  fill="#b6caff", anchor="mm", font=font)
        header.save(folder / f"{demo}.png")
        for col, prefix in enumerate([ref or ("web" if keyboard else "timed"), native]):
            path = folder / f"{prefix}-{demo}.mp4"
            cx, cy = (736, 460) if col else ((720, 547) if ref else (721, 546))
            if not popover:
                cy += 14
            if not path.is_file():
                raise FileNotFoundError(path)
            start = 0
            if not keyboard:
                result = measure(path, cx, cy, popover, dark)
                # New paired movies share the actual input clock. Keep aligned
                # measurements separately so a late start remains visible.
                if not ref:
                    start = max(0, result[0] - 0.75)
                if col == 0:
                    reference = result
                else:
                    aligned = np.abs(reference[1] - result[1]).mean()
                    raw = np.abs(reference[2] - result[2]).mean()
                    delta = (result[0] - reference[0]) * 1000
                    print(f"  Half-open difference {delta:.1f} ms, raw {raw:.1f} px, aligned {aligned:.1f} px")
                    def fields(item):
                        half, _, _, peak, rest, up, down, release, ring = item
                        return [round(half*1000,2), "" if release is None else round(half*1000-release,2),
                                peak, rest, round(up*1000,2), round(down*1000,2), ring]
                    report.append([demo, round(delta,2),round(raw,3),round(aligned,3)] + fields(reference) + fields(result))
            n = index*2 + col
            command += ["-i", path]
            top = cy - (208 if popover else 144)
            length = 3.0 if keyboard else 5.0
            filters.append(
                f"[{n}:v]fps=60,trim=start={start}:duration={length},setpts=PTS-STARTPTS,"
                f"crop={width}:416:{cx-width//2}:{top}:exact=1[v{n}]")
        filters.append(f"[v{index*2}][v{index*2+1}]hstack=inputs=2:shortest=1[p{index}]")
        filters.append(f"[{index+2*len(cases)}:v][p{index}]vstack=inputs=2:shortest=1,format=yuv420p[c{index}]")
    filters.append("".join(f"[c{i}]" for i in range(len(cases)))+f"concat=n={len(cases)}:v=1:a=0[out]")
    for dark, keyboard in cases:
        demo = name + ("-key" if keyboard else "") + ("-dark" if dark else "")
        command += ["-loop", "1", "-framerate", "60", "-i", folder / f"{demo}.png"]
    command += ["-filter_complex", ";".join(filters), "-map", "[out]", "-c:v", "libx264",
                "-crf", "15", "-preset", "fast", "-movflags", "+faststart",
                output / f"{title} Comparison.mp4"]
    subprocess.run(command, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--native", default="release")
    parser.add_argument("--reference", help="Reference prefix for both pointer and keyboard clips")
    parser.add_argument("--include-dark", action="store_true")
    parser.add_argument("--output", type=Path, default=Path("dist"))
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    columns = ["half_open_ms", "release_to_half_ms", "peak_px", "settled_px", "rise_ms", "fall_ms", "max_blue_pixels"]
    report = [["demo", "half_open_delta_ms", "raw_mae_px", "aligned_mae_px"] +
              [f"{side}_{key}" for side in ("react", "loom") for key in columns]]
    for name in ("popover", "select"):
        compare(args.folder, args.output, args.native, name, args.reference, args.include_dark, report)
    with (args.output / "Popup Motion.csv").open("w", newline="") as file:
        csv.writer(file).writerows(report)
