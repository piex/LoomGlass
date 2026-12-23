#!/usr/bin/env python3
"""Measure the white plus and its circular glass separately within each dark Pull frame."""
import argparse
import csv
import json
from pathlib import Path
import runpy

import numpy as np


def read_centers(pixels):
    # One captured pixel per point. Keep the centre at the shared edge of the
    # two middle pixels. The surrounding ruler and neighbouring pill are dim.
    y, x = np.mgrid[-39.5:40.5, -39.5:40.5]
    filled = np.hypot(x, y) < 14
    glass = []
    for cutoff in (60, 70, 75, 80, 90):
        weight = np.clip((pixels - cutoff + 1.5) / 3, 0, 1)
        weight[filled] = 1
        if not 1400 < weight.sum() < 3400:
            raise ValueError('Unreliable glass silhouette')
        glass.append([np.average(axis, weights=weight) for axis in (x, y)])

    # The brightest row and column are the crossbar and stem. Their immediate
    # neighbours include antialiasing. Estimate each axis independently.
    coords = np.arange(-24, 24) + .5
    plus = []
    for cutoff in range(175, 206, 5):
        bright = np.maximum(pixels[16:64, 16:64] - cutoff, 0)
        point = []
        for axis in (0, 1):
            signal = bright.sum(axis)
            peak = signal.argmax()
            if signal[peak] <= 0 or abs(coords[peak]) > 14:
                raise ValueError('Unreliable plus mark')
            index = np.abs(coords - coords[peak]) <= 2
            point.append(np.average(coords[index], weights=signal[index]))
        plus.append(point)
    return np.array(glass), np.array(plus)


def sample(path, web):
    read = runpy.run_path(str(Path(__file__).with_name('compare-controls.py')))['read']
    read.__globals__.update(W=576, H=288)
    center = (720, 547) if web else (736, 460)
    ts, frames = read(path, center)
    box = json.loads(path.with_suffix('.json').read_text())[0]
    x = round(box['x'] - center[0]) + 288
    y = round(box['y'] - 460) + 144
    if box['width'] != 48 or box['height'] != 48 or ts[-1] < 4.3:
        raise ValueError(f'Expected a complete dark Pull recording in {path}')
    indices = np.flatnonzero((ts >= .88) & (ts < 1.45))
    if not len(indices):
        raise ValueError(f'No recorded samples for the first pull in {path}')
    for i in indices:
        crop = frames[i, y-40:y+40, x-40:x+40].mean(2)
        glass, plus = read_centers(crop)
        body = np.median(glass, axis=0)
        mark = np.median(plus, axis=0)
        spread = [np.ptp(points, axis=0).max() for points in (glass, plus)]
        yield ['React' if web else 'Loom', path.stem, i, ts[i],
               *np.round([*body, *mark, *(mark-body), *spread], 4)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('reference', type=Path)
    parser.add_argument('native', type=Path, nargs='+')
    args = parser.parse_args()
    files = [args.reference, *args.native]
    if len(set(p.resolve() for p in files)) != len(files):
        raise ValueError('Duplicate input recording')
    rows = [row for i, file in enumerate(files) for row in sample(file, i == 0)]
    with args.output.open('w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow(('source', 'recording', 'frame', 'pts', 'glass_x', 'glass_y',
                         'plus_x', 'plus_y', 'relative_x', 'relative_y', 'glass_spread', 'plus_spread'))
        writer.writerows(rows)
    for source in ('React', 'Loom'):
        offsets = np.array([max(abs(r[8]), abs(r[9])) for r in rows if r[0] == source])
        print(source, len(offsets), 'frames, median', round(np.median(offsets), 3),
              'max', offsets.max(), 'over 1 px', (offsets > 1).sum())


if __name__ == '__main__':
    main()
