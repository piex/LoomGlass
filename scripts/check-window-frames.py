#!/usr/bin/env python3
"""Look for blank frames in the full native window before cropping a comparison."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import runpy
import subprocess

import numpy as np


def contrast(frames):
    # Ignore one 8 pt block around the window so a border cannot mask a whiteout.
    interior = frames[:, 1:-1, 1:-1]
    span = np.ptp(interior, axis=(1, 2))
    ink = (interior < 176).sum(axis=(1, 2))
    light = (interior > 80).sum(axis=(1, 2))
    suspect = (span < 40) | (ink < 10) | (light < 10)
    return span, ink, light, np.flatnonzero(suspect)


def inspect(movie):
    meta = subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries',
        'stream=width,height,nb_frames', '-of', 'json', movie,
    ])
    stream = json.loads(meta)['streams'][0]
    if (stream['width'], stream['height']) != (1440, 920):
        raise ValueError(f'Expected an uncropped native window in {movie}')
    # Keep every decoded frame, including closely spaced ScreenCaptureKit frames.
    data = subprocess.check_output([
        'ffmpeg', '-nostdin', '-loglevel', 'error', '-xerror', '-threads', '2',
        '-i', movie, '-map', '0:v:0', '-fps_mode', 'passthrough', '-enc_time_base', '1:60000',
        '-filter_threads', '1', '-vf', 'scale=180:115:flags=area', '-pix_fmt', 'gray',
        '-f', 'rawvideo', 'pipe:1',
    ])
    frames = np.frombuffer(data, np.uint8).reshape(-1, 115, 180)
    if not len(frames) or len(frames) != int(stream['nb_frames']):
        raise ValueError(f'Incomplete decode of {movie}')
    span, ink, light, flagged = contrast(frames)
    if len(flagged):
        print(movie, 'possible blank frames at zero-based indices', flagged[:12])
    return (movie.stem, len(frames), span.min(), ink.min(), light.min(), len(flagged),
            hashlib.sha256(movie.read_bytes()).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('raw', type=Path)
    parser.add_argument('prefix')
    parser.add_argument('output', type=Path)
    parser.add_argument('--popups', type=Path)
    parser.add_argument('--trials', action='store_true', help='Include the 14 deployment runs')
    args = parser.parse_args()
    plan = runpy.run_path(str(Path(__file__).with_name('verify-motion.py')))
    names = plan['paired'](plan['EXAMPLES'] + plan['POPUPS'])
    jobs = [(name, name) for name in names]
    if args.trials:
        jobs.extend((f'trial{i}-action-button-basic', 'action-button-basic') for i in range(1, 15))
    rows = []
    for name, scene in jobs:
        folder = args.popups if args.popups and plan['family'](scene) == 'popup' else args.raw
        movie = folder / f'{args.prefix}-{name}.mp4'
        if not plan['video_ok'](movie, scene):
            raise ValueError(f'Missing or incomplete recording at {movie}')
        rows.append(inspect(movie))
    args.output.mkdir(exist_ok=True, parents=True)
    with (args.output / 'Window Frames.csv').open('w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow(['recording', 'frames', 'min_luma_span', 'min_ink_blocks',
                         'min_light_blocks', 'suspect_frames', 'sha256'])
        writer.writerows(rows)
    count = sum(row[1] for row in rows)
    flagged = sum(row[5] for row in rows)
    print(f'Checked {count} frames in {len(rows)} native windows, {flagged} possible blank frames')
    if flagged:
        raise SystemExit(1)


if __name__ == '__main__':
    main()
