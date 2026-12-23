#!/usr/bin/env python3
"""Check every decoded frame of the moving ActionInSweep window. Requires NumPy and ffmpeg."""

import argparse
import csv
import json
from pathlib import Path
import subprocess

import numpy as np


def decode(movie):
    data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "stream=width,height:frame=best_effort_timestamp_time", "-of", "json", movie]))
    stream = data["streams"][0]
    timestamps = np.asarray([float(f["best_effort_timestamp_time"]) for f in data["frames"]])
    if stream["width"] != 456 or not 410 <= stream["height"] <= 480 or len(timestamps) < 100:
        raise ValueError(f"Expected the live ActionInSweep window, found {stream} with {len(timestamps)} frames")
    if not np.all(np.diff(timestamps) > 0):
        raise ValueError("Non-monotonic presentation times")
    # The button starts 18pt to the right of centre. Exclude the window chrome
    # and measure the three specified layout positions in content coordinates.
    x, y = 456 // 2 + 18, stream["height"] - 410 // 2
    raw = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", str(movie), "-vf",
        f"crop=192:136:{x-96}:{y-60}:exact=1,settb=1/60,setpts=N", "-enc_time_base", "filter",
        "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
    return timestamps, np.frombuffer(raw, dtype=np.uint8).reshape(len(timestamps), 136, 192, 3).astype(np.int16)


def examine(movie, csv_path, *, regression=False):
    pts, pixels = decode(movie)
    # Same interior and thresholds as the deployment regression. The upper
    # quartile permits white text, but not a grey line through the whole body.
    centers = np.array([60, 96, 44])
    blue = pixels[..., 2] - pixels[..., 0]
    # Locate each box on the two shoulders outside the audited rectangle.
    # Text and the checkmark do not bias the position toward an adjacent box.
    shoulders = np.concatenate((blue[:, :, 40:47], blue[:, :, 145:152]), axis=2)
    scores = np.array([np.mean(shoulders[:, y-18:y+19] > 75, axis=(1, 2)) for y in centers])
    slot = scores.argmax(axis=0)
    index = centers[slot, None] + np.arange(-16, 17)
    core = pixels[np.arange(len(pts))[:, None], index, 48:144, :]
    weakest = np.min(np.quantile(core[..., 2] - core[..., 0], 0.75, axis=2), axis=1)
    edges = np.abs(np.median(np.diff(core[..., 0], axis=1), axis=2))
    hard = np.maximum(edges[:, :7].max(axis=1), edges[:, 24:].max(axis=1))
    gaps = weakest < 40
    torn = hard >= 32
    changes = np.r_[0, 1 + np.flatnonzero(slot[1:] != slot[:-1])]
    if list(slot[changes]) != [0, 1, 2]:
        raise ValueError(f"Expected two relocations, got {list(zip(pts[changes],slot[changes]))[:12]}")
    # Also check the edge clear of text. A stale protection mask on a
    # relocation can refract just the bottom lip and leave the old shadow,
    # while *every* row in the narrower test above stays blue. Compare the
    # first draws at the new position to the settled colours a few ticks
    # later. Only compare within the new coordinate system.
    lip = blue[np.arange(len(pts))[:, None], centers[slot, None] + np.arange(19, 22), 48:144]
    lower = np.quantile(lip, 0.75, axis=2).mean(axis=1)
    # y=72...75 relative to the original centre, below the lower button.
    # This strip is empty after the upward jump.
    shadow = pixels[:, 132:136, 55:137, 0].mean(axis=(1, 2))
    edge_loss, ghost = np.zeros(len(pts)), np.zeros(len(pts))
    for jump in changes[1:]:
        transient = (pts >= pts[jump]) & (pts < pts[jump] + 0.045)
        reference = (pts >= pts[jump] + 0.045) & (pts < pts[jump] + 0.115)
        if not reference.any():
            raise ValueError("No frames after relocation")
        edge_loss[transient] = np.maximum(0, np.median(lower[reference]) - lower[transient])
        if jump == changes[-1]:
            ghost[transient] = np.maximum(0, np.median(shadow[reference]) - shadow[transient])
    affected = gaps | torn | (edge_loss >= 18) | (ghost >= 10)
    launch = pts[changes[1]] - 14/60
    active = (pts >= launch - 0.15) & (pts <= launch + 4.18)
    dt = np.diff(pts[active])
    if launch < 0.25 or pts[-1] < launch + 4.18 or len(dt) < 100 or max(dt) > 0.15:
        raise ValueError(f"Insufficient animation coverage, {len(dt)} intervals, launch at {launch:.3f}s")
    with csv_path.open("w", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        writer.writerow(["frame", "pts_s", "shift_pt", "blue_q75_min", "red_edge_max", "gap", "sharp_edge",
                         "bottom_loss", "old_shadow", "affected"])
        for i, t in enumerate(pts):
            writer.writerow([i, round(float(t), 6), centers[slot[i]]-60, weakest[i], hard[i], int(gaps[i]), int(torn[i]),
                             round(edge_loss[i], 3), round(ghost[i], 3), int(affected[i])])
    result = dict(file=movie.name, frames=len(pts), events_s=np.round(pts[changes[1:]], 3).tolist(),
                  gaps=int(gaps.sum()), sharp_edges=int(torn.sum()), affected=int(affected.sum()),
                  edge_loss=round(float(edge_loss.max()), 3), ghost=round(float(ghost.max()), 3),
                  min_blue=float(weakest.min()), max_step=float(hard.max()), longest_gap_ms=round(float(max(dt)*1000), 2))
    print(json.dumps(result))
    if regression:
        if edge_loss.max() < 18 or ghost.max() < 10:
            raise ValueError("Expected both an edge distortion and an old shadow in the regression recording")
    elif result["affected"]:
        raise ValueError(f"Possible seams in {movie}, frames {np.flatnonzero(affected)[:10]}")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("movie", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--regression", action="store_true", help="Require both known relocation failures")
    args = parser.parse_args()
    examine(args.movie, args.out, regression=args.regression)
