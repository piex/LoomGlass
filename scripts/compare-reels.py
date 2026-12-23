"""Compare six date reels in two real window recordings and their motion logs."""
from pathlib import Path
import argparse
import csv
import json
import math
import runpy
import subprocess

import numpy as np
from PIL import Image, ImageDraw, ImageFont


W, H, FPS = 448, 400, 60
read = runpy.run_path(str(Path(__file__).with_name('compare-controls.py')))['read']
read.__globals__.update(W=W, H=H)
columns = ('month', 'day', 'year', 'hour', 'minute', 'period')
events = [(350, 'Intro'), (3650, 'In an hour'), (5180, 'Monday'), (6600, 'Tomorrow'),
          (7770, 'Tap day'), (8710, 'Drag minutes'), (9900, 'Flick hour'),
          (10950, 'Catch hour'), (12100, 'Stretch AM'), (13800, 'Monday reset')]


def header(title):
    bar = Image.new('RGB', (2*W,44), '#17171b')
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', 16)
    d = ImageDraw.Draw(bar)
    for x, label in [(108, 'Reference  /  Chrome'), (W,title), (2*W-108, 'Loom  /  macOS')]:
        d.text((x,22),label,fill='#b6caff' if x == W else 'white',font=font,anchor='mm')
    return np.asarray(bar)


def read_json(path):
    return json.loads(path.read_text())


def changes(trace, offset):
    out = []
    prev = ''
    for t, _, text, *_ in trace:
        if text != prev:
            out.append([t+offset,text])
            prev = text
    return out


def positions(trace, native, i):
    # Measure distance to the nearest integer row, independent of calendars and wrap.
    if native:
        return np.array([[t, p[i]-round(p[i])] for t,p,*_ in trace])
    return np.array([[t+300, -math.asin(p[i][1]/120.96)*9/math.pi] for t,p,*_ in trace])


def landing(trace, native, i, start, stop):
    t, distance = positions(trace, native, i).T
    # Last sample more than half a point from an integer before this gesture ends.
    active = (t >= start) & (t < stop) & (abs(distance) > .5/42)
    return round(t[active][-1]-start) if active.any() else None


def analyze(folder, name, prefix, report):
    ref = read_json(folder/f'retina-{name}-trace.json')
    app = read_json(folder/f'{prefix}-{name}.trace.json')
    a, b = changes(ref,300), changes(app,0)
    # A later reset can hide a missed selection. Check the full ordered
    # sequence, including intermediate landings and interrupted gestures.
    if not a or not b or len(a) != len(b):
        raise ValueError(f'{name}: different number of selections {a} vs {b}')
    for (t,text),(u,actual) in zip(a,b,strict=True):
        if text != actual:
            raise ValueError(f'{name} at {t:.0f} ms: expected {text}, got {actual} at {u:.0f} ms')
        report.append([name,'summary',round(t),round(u),round(u-t),text,actual])
    reference_boxes = read_json(folder/f'retina-{name}.json')
    native_boxes = read_json(folder/f'{prefix}-{name}.json')
    if len(reference_boxes)!=9:
        raise ValueError(f'{name}: missing wheels or presets')
    for i,(ref_box,box) in enumerate(zip(reference_boxes,native_boxes,strict=True)):
        # The page center is x=720 in Chrome and x=736 inside the Loom article.
        for key in ('x','y','width','height'):
            diff = box[key] - ref_box[key] - (16 if key == 'x' else 0)
            if abs(diff) > .5:
                raise ValueError(f'{name}: control {i} {key} off by {diff:.3f} pt')
    for idx, (start, event) in enumerate(events):
        stop = events[idx+1][0] if idx+1 < len(events) else 15500
        for i, col in enumerate(columns):
            x = landing(ref,False,i,start,stop)
            y = landing(app,True,i,start,stop)
            if x is not None or y is not None:
                report.append([name,event+' / '+col,x,y,
                               y-x if None not in (x,y) else None,'',''])
    web = read_json(folder/f'retina-{name}-pointer.json')
    release = next(t for t,kind,*_ in web if kind=='pointerup' and 9800<t<10000)
    last = [(t,y) for t,kind,x,y in web if kind=='pointermove' and 0<release-t<60]
    if len(last) < 2:
        raise ValueError('Insufficient samples in web flick')
    speed = (last[0][1]-last[-1][1])*1000/(42*(last[-1][0]-last[0][0]))
    pointer = read_json(folder/f'{prefix}-{name}.pointer.json')
    native_speed = next(vel[3] for t,i,dy,samples,vel,_ in pointer if i==3 and 10150<t<10240 and vel[3])
    report.append([name,'flick rows/s',round(speed,3),round(native_speed,3),'','',''])
    # The preceding Tomorrow preset starts the hour at 9 (zero-based entry 8).
    # Compare both measured throws before the next press interrupts the glide.
    down_y = next(y for t,kind,x,y in web if kind=='pointerdown' and 9500<t<9700)
    release_y = next(y for t,kind,x,y in web if t==release and kind=='pointerup')
    travel = (down_y-release_y)/42
    raw = 8+travel+speed/3
    native_travel, native_goal = next((-dy/42,targets[3]) for t,i,dy,samples,vel,targets in pointer
                                      if i==3 and 10150<t<10240 and vel[3])
    native_raw = 8+native_travel+native_speed/3
    if math.floor(native_raw+.5) != native_goal:
        raise ValueError(f'Unexpected hour glide target {native_goal} for {native_raw}')
    report.append([name,'projected zero-based hour',round(raw,3),round(native_raw,3),'','',''])
    report.append([name,'projected dial hour',math.floor(raw+.5)%12+1,int(native_goal)%12+1,'','',''])


def render(folder, prefix, out):
    report = [['scene','metric','reference','loom','delta_ms','reference_value','loom_value']]
    # Validate both traces before starting ffmpeg with overwrite enabled.
    scenes = {'date-reel-basic': [], 'date-reel-basic-dark': []}
    for name, rows in scenes.items():
        analyze(folder, name, prefix, rows)
    cmd = ['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24',
           '-s',f'{2*W}x{H+44}','-r',str(FPS),'-i','-','-c:v','libx264',
           '-crf','14','-preset','veryfast','-pix_fmt','yuv420p','-movflags','+faststart',
           str(out / 'Date Reel Comparison.mp4')]
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as process:
        for name, rows in scenes.items():
            dark = name.endswith('-dark')
            report.extend(rows)
            ta, a = read(folder / ('retina-'+name+'.mp4'), (720,547))
            tb, b = read(folder / (prefix+'-'+name+'.mp4'), (736,460))
            times = .35 + np.arange(FPS*15)/FPS
            if min(ta[-1],tb[-1]) < times[-1]:
                raise ValueError('Truncated capture '+name)
            # Use capture clocks throughout, including animations interrupted mid-flight.
            left, right = (np.maximum(0,np.searchsorted(t,times,side='right')-1) for t in (ta,tb))
            frame = np.empty((H+44,W*2,3),np.uint8)
            for index,(i,j) in enumerate(zip(left,right)):
                ms=round(times[index]*1000)
                text=next(t for when,t in reversed(events) if when<=ms)
                if index==0 or text!=previous:
                    frame[:44]=header(('Dark' if dark else 'Light')+'   /   '+text)
                previous=text
                frame[44:,:W],frame[44:,W:]=a[i],b[j]
                process.stdin.write(frame.tobytes())
            for region,ys,xs in [('summary',slice(341,376),slice(26,422)),
                                 ('wheels',slice(33,275),slice(89,359)),
                                 ('presets',slice(283,340),slice(26,422))]:
                diffs = [np.abs(a[i,ys,xs].astype(np.int16)-b[j,ys,xs]).mean()
                         for i,j in zip(left[::6],right[::6])]
                report.append([name,region+' mean absolute RGB error','','','', '',round(np.mean(diffs),2)])
            del a,b
    if process.returncode:
        raise RuntimeError('Video encoder failed')
    with (out / 'Date Reel Motion.csv').open('w',newline='') as fp:
        csv.writer(fp).writerows(report)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('folder',type=Path)
    parser.add_argument('prefix')
    parser.add_argument('out',type=Path)
    args=parser.parse_args()
    args.out.mkdir(exist_ok=True,parents=True)
    render(args.folder,args.prefix,args.out)
