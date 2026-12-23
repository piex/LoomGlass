"""Compare Promise success in two light-mode 1440 x 920 window recordings.

Record the web demo first, then Loom, with a single click after 750 ms.
The final viewport is bottom aligned, so Chrome's title bar is excluded.
Requires numpy, Pillow, ffmpeg and ffprobe.
"""
import argparse
import json
import subprocess
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def decode(path):
    probe = subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries',
        'stream=width,height:frame=best_effort_timestamp_time', '-of', 'json', path])
    info = json.loads(probe)
    stream = info['streams'][0]
    if stream['width'] not in (1440, 1442) or stream['height'] < 920:
        raise ValueError(f'{path} needs a 1440 x 920 viewport at 1x scale')
    # Read each encoded frame once. Use its original presentation timestamp,
    # since ScreenCaptureKit skips unchanged frames even at a 60 Hz target.
    command = ['ffmpeg', '-loglevel', 'error', '-i', path, '-vf',
               'crop=1440:920:0:ih-920,settb=1/60,setpts=N', '-enc_time_base', 'filter',
               '-fps_mode', 'passthrough', '-f', 'rawvideo', '-pix_fmt', 'gray', '-']
    rows = []
    with subprocess.Popen(command, stdout=subprocess.PIPE) as video:
        for frame in info['frames']:
            pixels = video.stdout.read(920 * 1440)
            image = np.frombuffer(pixels, np.uint8).reshape(920, 1440)
            time = float(frame['best_effort_timestamp_time'])
            sidebar = int((image[:750, :320] < 160).sum())
            # Sample a text-free vertical strip for the top edge. A second
            # line of text identifies the first visible success frame.
            strip = image[810:880, 1320:1380].mean(1)
            edge = int(np.argmax(np.diff(strip))) + 811
            ink = int((image[803:906, 1070:1380] < 155).sum())
            rows.append((time, sidebar, edge, ink))
        if video.wait() or video.stdout.read(1):
            raise ValueError(f'Frame count mismatch in {path}')
    return np.array(rows).T


def measure(path, native):
    times, sidebar, edge, ink = decode(path)
    try:
        start = times[(ink > 90) & (times > .6)][0]
        success = times[(ink > 850) & (times > start + .25)][0]
    except IndexError as error:
        raise ValueError(f'No Promise transition detected in {path}') from error
    relative = times - success
    baseline = edge[(relative >= -.25) & (relative < 0)]
    if not len(baseline) or relative[-1] < .3:
        raise ValueError(f'Incomplete transition in {path}')
    growth = np.interp(np.arange(0, .301, .05), relative, np.median(baseline) - edge)
    print(path, len(times), 'frames, loading at', start, 's, success at', success, 's')
    print('Top edge rise in px at 0 to 300 ms in 50 ms steps', growth.round(1))
    if native:
        print('Frames with missing sidebar', int((sidebar < 1500).sum()))
        active = times[(times >= .75) & (relative <= .3)]
        print('Largest recorded frame interval during action (ms)', round(np.diff(active).max() * 1000, 1))
    return success


def export(web, loom, output, success_times):
    header = Image.new('RGB', (840, 42), '#18191c')
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', 16)
    for x, label in [(210, 'Reference  /  Chrome'), (630, 'Loom  /  macOS')]:
        ImageDraw.Draw(header).text((x, 21), label, font=font, anchor='mm', fill='white')
    filters = []
    for i, (end, bottom) in enumerate(zip(success_times, (126, 132))):
        filters.append(f'[{i}:v]fps=60,trim=start={end-2.25}:duration=3.25,'
                       f'setpts=PTS-STARTPTS,crop=420:126:1020:ih-{bottom}[v{i}]')
    filters += ['[v0][v1]hstack=inputs=2:shortest=1[pair]',
                '[2:v][pair]vstack=inputs=2,scale=1680:336:flags=lanczos,format=yuv420p[out]']
    subprocess.run(['ffmpeg', '-loglevel', 'error', '-n', '-i', web, '-i', loom,
                    '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', '840x42', '-r', '60', '-i', '-',
                    '-filter_complex', ';'.join(filters), '-map', '[out]', '-c:v', 'libx264',
                    '-preset', 'fast', '-crf', '15', '-movflags', '+faststart', output],
                   input=header.tobytes(), check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('reference', type=Path)
    parser.add_argument('loom', type=Path)
    parser.add_argument('--output', type=Path, help='New side-by-side MP4')
    args = parser.parse_args()
    events = measure(args.reference, False), measure(args.loom, True)
    if args.output:
        export(args.reference, args.loom, args.output, events)
