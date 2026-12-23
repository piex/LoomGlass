"""Compare actual Badge and Card window captures without retiming gestures."""
import argparse
import csv
import json
from pathlib import Path
import runpy
import subprocess

import numpy as np
from PIL import Image, ImageDraw, ImageFont

read = runpy.run_path(str(Path(__file__).with_name('compare-controls.py')))['read']
FPS = 60
EXAMPLES = ['colors', 'palette', 'product', 'dock', 'tint', 'inline']


def badge_phase(strip):
    # The blue channel separates white text from orange. Estimate phase of the
    # repeating word across the lens, tapering at the refracting ends.
    blue = strip[:, 4:18, :, 2].mean(axis=1)
    window = np.hanning(64) * np.exp(-2j*np.pi*np.arange(64)/40)
    return np.unwrap(np.angle((blue-blue.mean(0)) @ window))/(2*np.pi)


def badge_outline(reference, app):
    """Estimate lens displacement from time averages, without re-aligning footage."""
    # The words wrap continually and can start at different phases. Average
    # the same time interval on each host, then locate the stationary rim.
    target = reference[3:-3,3:-3]
    windows = np.lib.stride_tricks.sliding_window_view(app,target.shape[:2],axis=(0,1))
    cost = np.mean((windows.transpose(0,1,3,4,2)-target)**2, axis=(2,3,4))
    y,x = np.unravel_index(cost.argmin(),cost.shape)

    def refine(values, i):
        if i == 0 or i == len(values)-1:
            return float(i-3)
        a,b,c = values[i-1:i+2]
        return float(i-3 + .5*(a-c)/max(a-2*b+c,1e-9))

    dx, dy = refine(cost[y,:],x), refine(cost[:,x],y)
    # Omit both refracting ends and the outermost four pixels at top/bottom.
    color = (app-reference)[8:-8,17:-17].mean(axis=(0,1))
    return dx, dy, np.mean(abs(reference-app)), *color


def track_row(t, frames, y):
    # Track complete 12 px gaps only, excluding partial gaps at the capture edges.
    times, positions = [], []
    for time, image in zip(t, frames):
        if time < .10:
            continue
        line = np.ptp(image[y], axis=1)
        for left, right in [(30,125), (615,710)]:
            gap = line[left:right] < 52
            transitions = np.flatnonzero(np.diff(np.r_[False, gap, False]))
            for a, b in transitions.reshape(-1, 2):
                if a and b < len(gap) and 9 <= b-a <= 16:
                    times.append(time)
                    positions.append(left+(a+b)/2-102)
    if len(times) < 30:
        raise ValueError('Not enough unobscured gaps')
    travel = np.unwrap(np.array(positions)*(2*np.pi/108))*108/(2*np.pi)
    return np.polyfit(times, travel, 1)


def header(w, label):
    image = Image.new('RGB', (w*2, 48), '#17171b')
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', 17)
    for x, text, color in [(112, 'Reference  /  Chrome', 'white'),
                           (w, label, '#b6caff'), (2*w-112, 'Loom  /  macOS', 'white')]:
        draw.text((x, 24), text, anchor='mm', font=font, fill=color)
    return np.asarray(image)


def compare(folder, prefix, out, title, scenes, w, h, seconds, rows, outlines):
    zoom = title == 'Badge'
    read.__globals__.update(W=w, H=h)
    full_height = h + 48 + (144 if zoom else 0)
    cmd = ['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24',
           '-s', f'{2*w}x{full_height}', '-r', str(FPS), '-i', '-', '-c:v', 'libx264',
           '-crf', '14', '-preset', 'veryfast', '-pix_fmt', 'yuv420p', '-movflags', '+faststart',
           str(out / (title+' Comparison.mp4'))]
    with subprocess.Popen(cmd, stdin=subprocess.PIPE) as enc:
        for scene in scenes:
            for suffix in ['', '-dark']:
                name = scene + suffix
                a, left = read(folder / f'retina-{name}.mp4', (720, 547))
                b, right = read(folder / f'{prefix}-{name}.mp4', (736, 460))
                shift = 0.
                metrics = []
                if scene == 'card-basic':
                    shifts = []
                    for y, speed in [(114, -32.4), (174, 27)]:
                        v, x = track_row(a, left, y)
                        u, z = track_row(b, right, y)
                        metrics.append(('upper_px_s' if y == 114 else 'lower_px_s', v, u))
                        shifts.append(((x-z+54) % 108 - 54)/speed)
                    shift = np.mean(shifts)
                    if abs(shift) > .75 or np.ptp(shifts) > .15:
                        raise ValueError(f'{name}: check row offsets {shifts}, {metrics}')
                if scene == 'badge-basic':
                    def rates(t, frames):
                        y, x = h//2-66, w//2+137
                        phase = badge_phase(frames[:, y-11:y+11, x-32:x+32])
                        for start, end in [(0.15,.8),(1.8,2.7),(3.35,3.85),(4.4,4.9),(6.2,7.)]:
                            yield np.diff(np.interp([start,end],t,phase))[0]/(end-start)
                    for key, l, r in zip(['rest','hover','leave','reenter','settle'],rates(a,left),rates(b,right)):
                        metrics.append((key+'_cycles_s', l, r))
                if scene != 'card-widgets' and max(np.diff(a).max(), np.diff(b).max()) > .20:
                    raise ValueError('Gap over 200 ms in animation capture: '+name)
                start = .07+max(-shift, 0)
                timeline = start + np.arange(round(seconds*FPS))/FPS
                if a[-1] < timeline[-1] or b[-1] < timeline[-1]+shift:
                    raise ValueError('Recording too short: '+name)
                ia = np.searchsorted(a, timeline, side='right') - 1
                ib = np.searchsorted(b, timeline+shift, side='right') - 1
                top = header(w, scene.replace('-',' ').title() + ('   /   Dark' if suffix else '   /   Light'))
                frame = np.zeros((full_height,w*2,3), np.uint8)
                frame[:48] = top
                frame[48+h:] = 22
                errors = []
                if scene.startswith('badge'):
                    boxes = json.loads((folder / f'retina-{name}.json').read_text())
                    mask = np.zeros((h,w), bool)
                    for box in boxes:
                        x = w//2 + round(box['x']-720)
                        y = h//2 + round(box['y']-460)
                        hw = int(box['width']/2)
                        mask[y-11:y+11,x-hw:x+hw] = True
                        patches = [frames[indices,y-15:y+15,x-hw-5:x+hw+5].mean(axis=0)
                                   for frames,indices in ((left,ia),(right,ib))]
                        estimate = badge_outline(*patches)
                        if not np.isfinite(estimate).all() or max(map(abs,estimate[:2])) > 1:
                            raise ValueError(f"{name} {box['text']} lens moved: {estimate[:2]}")
                        outlines.append([name,box['text'],len(timeline),*[round(x,3) for x in estimate]])
                elif scene == 'card-basic':
                    mask = np.zeros((h,w), bool)
                    mask[56:232,144:320] = mask[56:232,340:596] = True
                else:
                    mask = np.ones((h,w), bool)
                for idx,(i,j) in enumerate(zip(ia,ib)):
                    for base, pixels in [(0,left[i]),(w,right[j])]:
                        # Only the isolated stage appears in the reference harness.
                        # Letterbox the same height on both sides to hide adjacent headings.
                        span = {'badge-colors': 204, 'badge-palette': 282,
                                'badge-dock': 128, 'badge-inline': 310,
                                'badge-tint': 264}.get(scene, h)
                        pad = (h-span)//2
                        frame[48:48+h,base:base+w] = 22
                        frame[48+pad:48+h-pad,base:base+w] = pixels[pad:h-pad]
                        if zoom:
                            x,y = w//2+137,h//2-66
                            detail = pixels[y-16:y+16,x-48:x+48]
                            center = base + w//2
                            frame[-136:-8,center-192:center+192] = np.asarray(
                                Image.fromarray(detail).resize((384,128),Image.Resampling.LANCZOS))
                    if idx % 6 == 0:
                        errors.append(np.abs(left[i][mask].astype(np.int16)-right[j][mask]).mean())
                    enc.stdin.write(frame.tobytes())
                print(name, f'offset {shift:.3f}s, ROI MAE {np.mean(errors):.2f}', metrics, flush=True)
                for metric, l, r in metrics:
                    rows.append([name, metric, round(l,3), round(r,3), '', ''])
                rows.append([name, 'rgb_mae_0_255', '', '', round(shift,4), round(np.mean(errors),3)])
                del left, right
    if enc.returncode:
        raise RuntimeError(title)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('folder',type=Path)
    parser.add_argument('prefix')
    parser.add_argument('out',type=Path)
    parser.add_argument('--only', choices=['Badge','Badge Examples','Card','Card Widgets'])
    args = parser.parse_args()
    args.out.mkdir(exist_ok=True, parents=True)
    rows = [['demo','metric','reference','loom','loom_start_offset_s','mean_rgb_error']]
    outlines = [['demo','text','samples','outline_dx_px','outline_dy_px','mean_frame_rgb_mae',
                 'inner_red_delta','inner_green_delta','inner_blue_delta']]
    for title, scenes, w,h,seconds in [
            ('Card',['card-basic'],740,288,7),
            ('Card Widgets',['card-widgets'],644,470,1.4),
            ('Badge',['badge-basic'],420,196,7),
            ('Badge Examples',['badge-'+x for x in EXAMPLES],516,336,3.4)]:
        if not args.only or title == args.only:
            compare(args.folder,args.prefix,args.out,title,scenes,w,h,seconds,rows,outlines)
    if len(outlines) > 1:
        with (args.out / ((args.only or 'Badge')+' Alignment.csv')).open('w',newline='') as fp:
            csv.writer(fp).writerows(outlines)
    with (args.out / ((args.only or 'Surfaces')+' Motion.csv')).open('w',newline='') as fp:
        csv.writer(fp).writerows(rows)
