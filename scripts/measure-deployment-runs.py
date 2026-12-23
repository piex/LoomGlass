"""Measure every cold launch in a series of native deployment recordings.
Retain incomplete or late runs. ScreenCaptureKit can hold idle frames for
longer than the UI timer, so these clocks are reported independently.
"""
import argparse
import csv
import json
from pathlib import Path
import subprocess


def assess(trace_file):
    samples = json.loads(trace_file.read_text())
    movie = trace_file.with_name(trace_file.name.removesuffix('-wave.json') + '.mp4')
    if not movie.is_file() or not samples:
        raise ValueError(f'Missing recording or trace for {trace_file}')
    pts = sorted(1000*float(t) for t in subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries',
        'packet=pts_time', '-of', 'csv=p=0', movie], text=True).splitlines() if t)
    if not pts or pts[-1] < 7800:
        raise ValueError(f'Incomplete movie {movie}')
    def first(test):
        return next((r['ms'] for r in samples if test(r)), None)
    def gap(stamps, start, end):
        times = [start] + [t for t in stamps if start < t < end] + [end]
        delta, at = max((b-a, a) for a,b in zip(times,times[1:]))
        return round(delta,2), round(at,2)
    # These are the scheduled input times in record-controls.swift. Keep
    # the fixed 3.23 s landing check even if a run is delayed.
    pending = first(lambda r: r['phase'] == 1)
    landed = first(lambda r: r['phase'] == 2)
    cleared = first(lambda r: landed and r['ms'] > landed and not r['visible'])
    duration = cleared-landed if cleared and landed else None
    state_gap, start = gap([r['ms'] for r in samples], 720, 7050)
    movie_gap, _ = gap(pts, 720, 3400)
    ok = (pending and landed and landed <= 3230 and duration and abs(duration-4180) < 120
          and max(state_gap,movie_gap) <= 150 and samples[-1]['phase']==0)
    row = [movie.stem, pending, landed, duration, state_gap, start, movie_gap, 'ok' if ok else 'inspect']
    return [round(v,2) if isinstance(v,float) else v for v in row]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('traces',type=Path,nargs='+')
    parser.add_argument('--output',type=Path,default=Path('dist/Deployment Runs.csv'))
    args = parser.parse_args()
    rows = [assess(path) for path in args.traces]
    with args.output.open('w', newline='') as file:
        writer = csv.writer(file)
        writer.writerow(['recording','pending_ms','success_ms','wave_duration_ms','max_state_gap_ms',
                         'state_gap_at_ms','max_movie_gap_through_crest_ms','result'])
        writer.writerows(rows)
    bad = [row[0] for row in rows if row[-1]!='ok']
    print(len(rows),'recordings,',len(bad),'require inspection',*bad)
    return int(bool(bad))


if __name__ == '__main__':
    raise SystemExit(main())
