"""Decode window recordings of the menu demos, measure travel and export paired clips.

Use a 1440 x 920 viewport, scroll the trigger row to 460 pt and press after 650 ms.
Keep the menu open for at least 900 ms. The View example also selects Preview and Size.
Requires ffmpeg, ffprobe, numpy and Pillow.
"""
import argparse
import csv
import json
from pathlib import Path
import subprocess

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def decode(path, x, y, horizontal):
    info = json.loads(subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'v:0',
        '-show_entries', 'frame=best_effort_timestamp_time', '-of', 'json', path]))
    # Decode each stored frame once. ScreenCaptureKit can skip unchanged frames.
    w, h = (278, 80) if horizontal else (80, 450)
    x -= 0 if horizontal else 40
    y -= 40 if horizontal else 0
    cmd = ['ffmpeg', '-v', 'error', '-i', path, '-vf',
           f'crop={w}:{h}:{x}:{y}:exact=1,settb=1/60,setpts=N', '-enc_time_base', 'filter',
           '-fps_mode', 'passthrough', '-f', 'rawvideo', '-pix_fmt', 'gray', '-']
    with subprocess.Popen(cmd, stdout=subprocess.PIPE) as video:
        for frame in info['frames']:
            pixels = np.frombuffer(video.stdout.read(w * h), np.uint8).reshape(h, w)
            yield float(frame['best_effort_timestamp_time']), pixels.T if horizontal else pixels
    if video.returncode:
        raise RuntimeError(path)


def travel(path, x, y, target, horizontal):
    rows = []
    for t, pixels in decode(path, x, y, horizontal):
        if t < .88 or t > 1.62:
            continue
        # Look for a light panel dropping into a dark shadow across the central strip.
        # Restrict the scan to the landing area to exclude the trigger and row dividers.
        strip = pixels[:, 24:56].astype(float)
        inside = strip[1:-9]
        outside = (strip[5:-5] + strip[7:-3] + strip[9:-1]) / 3
        score = ((inside >= 239) & (outside <= 229) & (inside - outside >= 16)).sum(axis=1)
        lo, hi = target - 34, int(target * 1.18)
        # A one-pixel border of the next demo can also cross this strip.
        # Require a sustained transition before accepting the outermost edge.
        supported = (score[lo:hi] >= 22).astype(int)
        valid = np.flatnonzero(np.convolve(supported, [1, 1, 1], mode='valid') == 3) + 2
        if valid.size:
            pos = int(valid[-1]) + lo
            rows.append((t, pos + 2, int(score[pos])))
    if not rows or not any(t >= 1.38 for t, _, _ in rows):
        raise ValueError(f'No settled edge in {path}')
    rest = np.median([p for t, p, _ in rows if t >= 1.38])
    peak = max(p for _, p, _ in rows)
    print(path.name, 'settled', rest, 'peak', peak, 'overshoot', peak - rest)
    with path.with_suffix('.csv').open('w', newline='') as file:
        writer = csv.writer(file)
        writer.writerow(['pts_seconds', 'edge_px', 'support_px'])
        writer.writerows(rows)
    # The leading edge can stay within 1px of its maximum for several frames.
    return float(np.median([t for t, p, _ in rows if p >= peak - 1]))


def export(folder, native, output, dropdown):
    title = 'Dropdown Menu' if dropdown else 'Menu'
    names = ['basic', 'stretch', 'group'] if dropdown else ['basic', 'sides', 'options']
    prefix = 'dropdown-menu-' if dropdown else 'menu-'
    command = ['ffmpeg', '-v', 'error', '-y']
    filters = []
    header = Image.new('RGB', (1152, 48), '#17171b')
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', 18)
    for x, text in [(288, 'Reference  /  Chrome'), (864, 'Loom  /  macOS')]:
        ImageDraw.Draw(header).text((x, 24), text, fill='white', anchor='mm', font=font)
    header.save(folder / 'header.png')
    for i, name in enumerate(names):
        pointer = (prefix + name) in ['menu-basic', 'dropdown-menu-stretch']
        for col, label in enumerate(['web', native]):
            if col == 0 and pointer:
                label = 'pointer'
            path = folder / f'{label}-{prefix}{name}.mp4'
            if not path.is_file():
                raise FileNotFoundError(path)
            cx, cy = (736, 460) if col else (721, 546)
            start = 0
            if not dropdown:
                target = dict(basic=253, sides=208, options=358)[name]
                peak_time = travel(path, cx + (56 if name == 'sides' else 0), cy, target, name == 'sides')
                start = max(0, peak_time - 1)
            n = 2*i + col
            command += ['-i', path]
            # Preserve playback speed and align the Menu peaks one second in.
            top = cy - (230 if dropdown or name == 'sides' else 96)
            duration = 4.2 if name == 'options' else 3.2
            filters.append(f'[{n}:v]fps=60,trim=start={start}:duration={duration},setpts=PTS-STARTPTS,'
                           f'crop=576:512:{cx-288}:{top}:exact=1[v{n}]')
        filters.append(f'[v{2*i}][v{2*i+1}]hstack=inputs=2:shortest=1[p{i}]')
    filters += ['[p0][p1][p2]concat=n=3:v=1:a=0[pair]',
                '[6:v][pair]vstack=inputs=2:shortest=1,format=yuv420p[out]']
    command += ['-loop', '1', '-framerate', '60', '-i', folder / 'header.png',
                '-filter_complex', ';'.join(filters), '-map', '[out]', '-c:v', 'libx264',
                '-crf', '15', '-preset', 'fast', '-movflags', '+faststart', output / f'{title} Comparison.mp4']
    subprocess.run(command, check=True)


def paired(folder, native, output, dropdown):
    """Both themes at the input clocks. Measure the panel at its DOM bounds.
    The score tracks pixels that differ from rest, independently per renderer.
    It does not time-warp the clips or move either image to improve the error.
    """
    import runpy
    common = runpy.run_path(str(Path(__file__).with_name('compare-groups.py')))
    read, header = common['read'], common['header']
    # Use the same viewport on both windows. Keep the trigger, the open
    # panel and its shadow in view without capturing the next doc heading.
    width, height = (576,376) if dropdown else (528,436)
    read.__globals__.update(W=width,H=height)
    title = 'Dropdown Menu' if dropdown else 'Menu'
    names = ['basic','stretch','group'] if dropdown else ['basic','sides','options']
    prefix = 'dropdown-menu-' if dropdown else 'menu-'
    result = [['demo','react_open_80_ms','loom_open_80_ms','react_close_80_ms','loom_close_80_ms',
               'open_delta_ms','close_delta_ms','settled_rgb_mae','moving_rgb_mae']]

    def progress(t, frames, ys, xs, closing):
        old = frames[np.searchsorted(t,0.3,side='right')-1,ys,xs].astype(np.float32)
        new = frames[np.searchsorted(t,1.55,side='right')-1,ys,xs].astype(np.float32)
        delta = abs(new-old).mean(axis=2)
        mask = delta > 35
        if mask.sum() < 100:
            raise ValueError('No menu contrast in panel')
        def crossing(target, start, end):
            for k in np.flatnonzero((t>=start)&(t<=end)):
                err = abs(frames[k,ys,xs][mask]-target[mask]).mean(axis=1)
                if np.minimum(err/delta[mask],1).mean() <= 0.2:
                    return float(t[k]*1000)
            raise ValueError('Missing transition at '+str(start))
        return crossing(new,0.65,1.61),crossing(old,closing,closing+1.1)

    cmd = ['ffmpeg','-y','-v','error','-f','rawvideo','-pix_fmt','rgb24',
           '-s',f'{width*2}x{height+44}','-framerate','60','-i','-','-c:v','libx264','-threads','3',
           '-crf','14','-preset','veryfast','-pix_fmt','yuv420p','-movflags','+faststart',
           output / (title+' Comparison.mp4')]
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as encoder:
        for theme in ['', '-dark']:
            for scene in names:
                name = prefix + scene + theme
                duration = 4.2 if scene == 'options' else 3.2
                closing = 2.825 if scene == 'options' else 1.665
                extra = {'menu-options':158,'menu-basic':58,'dropdown-menu-stretch':46}.get(prefix+scene,0)
                pan = 24 if scene in ('sides','options','group') else 0
                x,y,w,h = next(e['box'] for e in json.loads((folder/f'retina-{name}.json').read_text())['opened']
                               if e['role']=='menu')
                left = round(x-720-pan+(width-w)/2)
                top = round(y-460-extra+(height-h)/2)
                if left<0 or top<0 or left+w>width or top+h>height:
                    raise ValueError('Panel outside '+name)
                ys,xs = slice(top,top+round(h)),slice(left,left+round(w))
                ta,a = read(folder/f'retina-{name}.mp4',(720+pan,547+extra))
                tb,b = read(folder/f'{native}-{name}.mp4',(736+pan,460+extra))
                ao,ac = progress(ta,a,ys,xs,closing)
                bo,bc = progress(tb,b,ys,xs,closing)
                times = np.arange(round(60*duration))/60
                bar = header(width,title+'  ·  '+scene.title()+('  ·  Dark' if theme else '  ·  Light'))
                errors = []
                for t, i, j in zip(times,np.searchsorted(ta,times,side='right')-1,
                                    np.searchsorted(tb,times,side='right')-1):
                    l,r = a[max(i,0)],b[max(j,0)]
                    errors.append(np.abs(l[ys,xs].astype(np.int16)-r[ys,xs]).mean())
                    encoder.stdin.write(bar.tobytes())
                    encoder.stdin.write(np.concatenate((l,r),axis=1).tobytes())
                settled = np.mean(np.array(errors)[(times>=1.45)&(times<=1.59)])
                active = np.mean(np.array(errors)[((times>=.65)&(times<1.45)) |
                                                   ((times>=closing)&(times<=closing+.75))])
                result.append([name]+[round(v,3) for v in (ao,bo,ac,bc,bo-ao,bc-ac,settled,active)])
                del a,b
    if encoder.returncode:
        raise RuntimeError('Encoding '+title+' failed')
    with (output/(title+' Motion.csv')).open('w',newline='') as f:
        csv.writer(f).writerows(result)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path)
    parser.add_argument('--paired', action='store_true', help='retina- recordings of both themes and motion metrics')
    parser.add_argument('--native', default='release')
    parser.add_argument('--output', type=Path, default=Path('dist'))
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    for dropdown in [False, True]:
        (paired if args.paired else export)(args.folder,args.native,args.output,dropdown)
