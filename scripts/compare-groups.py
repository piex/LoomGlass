"""Compare the three GlassButtonGroup examples using the original capture clocks."""
from pathlib import Path
import argparse
import csv
import json
import runpy
import subprocess

import numpy as np
from PIL import Image, ImageDraw, ImageFont

helpers = runpy.run_path(str(Path(__file__).with_name('compare-controls.py')))
read, content_offset = helpers['read'], helpers['content_offset']
FPS = 60
scenes = [('basic', 'Button Group', 576, 372, 42, 10.5),
          ('split', 'Split Buttons', 664, 180, 0, 7),
          ('vertical', 'Map Controls', 576, 320, 0, 8)]


def header(w, title):
    bar = Image.new('RGB', (2*w,44), '#17171b')
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', 16)
    d = ImageDraw.Draw(bar)
    for x, label in [(110, 'Reference  /  Chrome'), (w,title), (2*w-110,'Loom  /  macOS')]:
        d.text((x,22),label,fill='#b6caff' if x == w else 'white',font=font,anchor='mm')
    return np.asarray(bar)


def measure(folder, name, prefix, report):
    web = json.loads((folder/f'retina-{name}-trace.json').read_text())
    app = json.loads((folder/f'{prefix}-{name}.trace.json').read_text())
    if '-basic' in name:
        # Compare the two labels by the displacement of the neighboring white group.
        # The native hit box of Archive is the first half of the shared body.
        def travel(rows, center):
            return np.array([(r[0],r[1][1][0]-center) for r in rows])
        a = travel(web, web[0][1][1][0])
        b = travel(app, app[0][1][1][0])
        for label,start,end in [('Back',550,1400),('Reverse',2120,2680),('Snooze',4200,5100)]:
            def events(values):
                t,x = values.T
                sign = -1 if label=='Snooze' else 1
                span = (t>=start)&(t<end)
                peak = (sign*x[span]).max()
                if peak < 1:
                    raise ValueError(f'{name}: no movement during {label}')
                return [peak]+[t[np.flatnonzero(span & (sign*x>=fraction*peak))[0]]-start
                               for fraction in (.1,.5,.9)]
            for metric, left,right in zip(('travel_px','10%_ms','50%_ms','90%_ms'),events(a),events(b)):
                report.append([name,label+' '+metric, round(left,2),round(right,2),round(right-left,2)])
        if app[-1][5]!='Add label' or app[-1][3] or web[-1][1][-1]:
            raise ValueError('Menu selection or dismissal failed')
        for rows in [web,app]:
            open_state = [bool(row[3] if rows is app else row[1][-1]) for row in rows]
            if sum(x and not prev for x,prev in zip(open_state[1:],open_state)) != 2:
                raise ValueError('Missing menu opening')
    elif '-vertical' in name:
        def levels(trace):
            seq = []
            for row in trace:
                level = int(row[2])
                if not seq or seq[-1][0]!=level:
                    seq.append((level,row[0]))
            return seq
        a,b = levels(web),levels(app)
        for seq in [a,b]:
            if [v for v,t in seq] != [3,4,5,4,3,2,1,2]:
                raise ValueError(f'Zoom sequence incorrect: {seq}')
        for (level,x),(_,y) in zip(a[1:],b[1:]):
            report.append([name,'zoom_'+str(level)+'_ms',round(x),round(y),round(y-x)])
    else:
        for run, trace in [('reference',web), ('loom',app)]:
            gap = np.diff([row[0] for row in trace]).max()
            if gap > 150:
                raise ValueError(f'{name}: {run} trace stalled for {gap:.0f} ms')
        if not {38,39,40,41,42}.issubset({row[-1] for row in app}):
            raise ValueError('A split group did not respond to press')


def inline_offsets(web, app, box, side, padding):
    """A long label can hide an offset SVG in a whole-button correlation."""
    size, gap = (20, 10) if box['height'] == 64 else (18, 8)
    # content_offset trims 12 pt per side. Keep 2 pt beyond each run so
    # neither patch includes the other run, even with fractional advances.
    for part, dx, span in [
        ('icon', side*(box['width']/2-padding-size/2), size),
        ('text', -side*(size+gap)/2, box['width']-2*padding-size-gap),
    ]:
        patch = dict(box, x=box['x']+dx, width=span+28)
        yield part, content_offset(web, app, patch)


def split_alignment(folder, name, times, ta, a, tb, b, left, right, rows):
    boxes = json.loads((folder/f'retina-{name}.json').read_text())
    # Chrome returns only buttons. The passive branch occupies the space
    # between the leading 4px inset and the 5px separator before Copy.
    x,y,w,_ = json.loads((folder/f'retina-{name}-trace.json').read_text())[0][1][1]
    start, end = x-w/2+4, boxes[2]['x']-boxes[2]['width']/2-5
    boxes.insert(2, dict(x=(start+end)/2,y=y,width=end-start,height=40,text='main'))
    if len(boxes) != 13:
        raise ValueError(f'{name}: missing toolbar content')
    # Sample every item at rest, then the entire active group at 60 Hz.
    rest = a[np.searchsorted(ta,.20)], b[np.searchsorted(tb,.20)]
    ranges = [(0.50,2.13)]*2 + [(2.13,3.64)]*2 + [(3.64,4.55)]*3 + [(4.55,5.43)]*3 + [(5.43,7.0)]*3
    for i, (box,(lo,hi)) in enumerate(zip(boxes,ranges,strict=True)):
        dx,dy,score = content_offset(*rest,box)
        label = box['text'] or 'chevron'
        rows.append([name,i,label,200,dx,dy,score])
        if dx or dy or score < .8:
            raise ValueError(f'{name} {i} {label} at rest: {(dx,dy,score)}')
        if i in (2,3):
            for part, offset in inline_offsets(*rest,box,-1,18):
                rows.append([name,i,f'{label} {part}',200,*offset])
                if offset[:2] != (0,0) or offset[2] < .8:
                    raise ValueError(f'{name} {label} {part} at rest: {offset}')
        for k in np.flatnonzero((times>=lo)&(times<hi)):
            result = content_offset(a[left[k]],b[right[k]],box)
            rows.append([name,i,label,round(1000*times[k],1),*result])


def split_flash(name, ta, a, tb, b, report):
    # The strip below Copy avoids glyphs and the curved rim. A flash which
    # survives until the next press leaves this part of the lens too bright.
    times = np.arange(2.4,4.26,.1)
    def brightness(t, frames):
        strip = frames[:,54:62,400:490,:].mean(axis=(1,2,3))
        return np.interp(times,t,strip)
    ref, app = brightness(ta,a), brightness(tb,b)
    for time,x,y in zip(times,ref,app,strict=True):
        report.append([name,f'Copy brightness {time:.1f}s',round(x,2),round(y,2),round(y-x,2)])
    error = abs(ref-app).mean()
    report.append([name,'Copy brightness mae','','',round(error,2)])
    if error > 10:
        raise ValueError(f'{name}: Copy flash deviates by {error:.2f} levels')


def split_centers(frame):
    # Centers from the upstream layout, in the common 664 x 180 crop.
    # Find each silhouette independently of text, dividers and soft shadows.
    bodies = [(220,46,150,48), (415,46,208,48), (112,134,166,32),
              (305,134,189,40), (526,134,220,48)]
    for x,y,w,h in bodies:
        x0,y0 = x-w//2-6, y-h//2-6
        crop = frame[y0:y0+h+12,x0:x0+w+12].astype(int)
        mask = np.abs(crop-frame[0,0]).max(2)>65
        xs = np.flatnonzero(mask.sum(0)>h*.35)
        ys = np.flatnonzero(mask.sum(1)>w*.4)
        if len(xs)<w-8 or len(ys)<h-3:
            raise ValueError(f'Missing or displaced glass near {x}, {y}')
        yield x0+(xs[0]+xs[-1]+1)/2, y0+(ys[0]+ys[-1]+1)/2


def export(folder, prefix, out, scene, title, w, h, dy, seconds, report):
    alignment = [['demo','index','label','time_ms','content_dx','content_dy','correlation']]
    read.__globals__.update(W=w,H=h)
    cmd = ['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24',
           '-s',f'{2*w}x{h+44}','-r',str(FPS),'-i','-','-c:v','libx264',
           '-crf','14','-preset','veryfast','-pix_fmt','yuv420p','-movflags','+faststart',
           str(out / (title+' Comparison.mp4'))]
    checks = {'': [], '-dark': []}
    for suffix, rows in checks.items():
        measure(folder,'button-group-'+scene+suffix,prefix,rows)
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as process:
        for suffix, rows in checks.items():
            name = 'button-group-'+scene+suffix
            report.extend(rows)
            ta, a = read(folder / ('retina-'+name+'.mp4'),(720,547+dy))
            tb, b = read(folder / (prefix+'-'+name+'.mp4'),(736,460+dy))
            if scene == 'split':
                reference = split_centers(a[np.searchsorted(ta,.20)])
                actual = split_centers(b[np.searchsorted(tb,.20)])
                for index,(p,q) in enumerate(zip(reference,actual)):
                    for axis,x,y in zip('xy',p,q):
                        report.append([name,f'body_{index}_center_{axis}',x,y,y-x])
                        if abs(x-y)>1:
                            raise ValueError(f'{name} body {index} shifted along {axis}: {y-x}')
            times = .06 + np.arange(round(FPS*seconds))/FPS
            if min(ta[-1],tb[-1]) < times[-1]:
                raise ValueError('Truncated capture '+name)
            left,right = (np.searchsorted(t,times,side='right')-1 for t in (ta,tb))
            if scene == 'split':
                split_alignment(folder,name,times,ta,a,tb,b,left,right,alignment)
                split_flash(name,ta,a,tb,b,report)
            frame = np.empty((h+44,w*2,3),np.uint8)
            frame[:44] = header(w,title+('  /  Dark' if suffix else '  /  Light'))
            for i,j in zip(left,right):
                frame[44:,:w],frame[44:,w:] = a[i],b[j]
                process.stdin.write(frame.tobytes())
            regions = {'basic':[('toolbar',slice(105,183),slice(38,530)),
                                ('menu',slice(168,352),slice(280,472))],
                       'vertical':[('map',slice(0,h),slice(0,w)),('controls',slice(77,243),slice(465,562))],
                       'split':[('split',slice(0,h),slice(0,w))]}[scene]
            for region,ys,xs in regions:
                samples = [np.abs(a[i,ys,xs].astype(np.int16)-b[j,ys,xs]).mean()
                           for time,i,j in zip(times[::6],left[::6],right[::6])
                           if region!='menu' or 6.25<time<7.5 or 8.7<time<9.8]
                report.append([name,region+' rgb_mae','','',round(np.mean(samples),3)])
            del a,b
    if process.returncode:
        raise RuntimeError('Video encoder failed')
    if scene == 'split':
        with (out/'Split Button Alignment.csv').open('w',newline='') as fp:
            csv.writer(fp).writerows(alignment)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('folder',type=Path)
    parser.add_argument('prefix')
    parser.add_argument('out',type=Path)
    args=parser.parse_args()
    args.out.mkdir(exist_ok=True,parents=True)
    report=[['demo','metric','reference','loom','difference']]
    for scene in scenes:
        export(args.folder,args.prefix,args.out,*scene,report)
    with (args.out/'Button Group Motion.csv').open('w',newline='') as fp:
        csv.writer(fp).writerows(report)
