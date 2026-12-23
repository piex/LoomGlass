"""Check both carousel recordings, at original speed on a single movie clock.

Video pixels use presentation timestamps. Trace errors are also measured relative
to the first event observed by each UI, independently of movie encoding time.
"""
import argparse
import csv
import json
from pathlib import Path
import subprocess as sp

import numpy as np
from PIL import Image, ImageDraw, ImageFont

FPS = 60
START = 0.35
DURATION = 17.2
PLAN = json.loads(Path(__file__).with_name('carousel-gestures.json').read_text())
EXPECTED = [1, 2, 1, 4, 3, 4, 4, 4, 5, 5]


def read_log(path):
    log = json.loads(path.with_suffix('.trace.json').read_text())
    if [line[2] for line in log['events']] != EXPECTED:
        raise ValueError(f'Unexpected slide order in {path}')
    if not (log['events'][6][3] and log['events'][7][4] and not log['events'][9][3]):
        raise ValueError(f'Unexpected autoplay in {path}')
    return log


def timeline(rows, pitch):
    times = np.array([row['ms'] for row in rows])
    page = np.array([row['selected'] for row in rows])
    # The Loom view culls invisible slides. Derive the track position from
    # the mounted slide nearest the middle, with no access to solver state.
    centers = np.asarray([row['place'] for row in rows], dtype=float)
    closest = np.nanargmin(abs(centers), axis=1)
    position = closest*pitch - centers[np.arange(len(centers)), closest]
    spot = np.array([row['widths'] for row in rows])
    # Chrome reports translate:none on the initial hidden frame. Its
    # visible position starts at 40, so only compare where both are visible.
    translate = np.array([row['rise'] if row['opacity'] > 0 else np.nan for row in rows])
    separated = np.array([row['out'] for row in rows])
    change = np.nonzero(np.diff(page) != 0)[0]+1
    if not np.array_equal(page[change], [2,1,4,3,4,5]):
        raise ValueError(f'Unexpected changes {page[change]}')
    if np.max(abs(np.sum(spot,axis=1)-72)) > 1.6:
        raise ValueError('Indicator changed total width')
    return dict(ms=times, x=position, widths=spot, rise=translate, out=separated,
                switches=times[change], pages=page)


def compare_motion(demo, a, b, report):
    sections = ['arrival','neighbor','drag','release','indicator','previous','next','play','hover','rotation','pause']
    def times(data):
        up, back, dot, prev, nxt, auto = data['switches']
        return [PLAN['reveal'],up,PLAN['drag'],back,dot,prev,nxt,PLAN['play'],PLAN['hover'],auto,PLAN['pause'],PLAN['end']]
    ta = times(a)
    tb = times(b)
    diffs = []
    for k,name in enumerate(sections):
        elapsed = np.arange(0,min(np.diff(ta)[k],np.diff(tb)[k]),1000/FPS)
        def sample(data,t):
            def interp(seq):
                return np.interp(elapsed+t,data['ms'],seq)
            return np.stack([interp(data['x']),interp(data['rise']),interp(data['out']),
                             *[interp(w) for w in data['widths'].T]],axis=1)
        ref, native = sample(a,ta[k]),sample(b,tb[k])
        error = abs(native-ref)
        # Compare on the unshifted movie clock too. This includes the
        # difference in when each host actually observed the input.
        raw = abs(sample(b, ta[k])[:,0]-ref[:,0])
        diffs.extend(error[:,0])
        stats = [ta[k],tb[k],error[:,0].mean(),np.percentile(error[:,0],95),np.nanmax(error[:,1]),
                 error[:,2].max(),error[:,3:].max(),ref[-1,0],native[-1,0],
                 tb[k]-ta[k],raw.mean(),np.percentile(raw,95)]
        report.writerow([demo,name,*[round(x,3) for x in stats]])
    print(demo, 'event lag (ms)', np.round(b['switches']-a['switches'],1),
          'position MAE/p95 (pt)',np.round([np.mean(diffs),np.percentile(diffs,95)],2))


def header(w,title):
    bar = Image.new('RGB',(2*w,44),'#17171b')
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf',16)
    draw = ImageDraw.Draw(bar)
    for x,label in [(100,'React  /  Chrome'),(w,title),(2*w-100,'Loom  /  macOS')]:
        draw.text((x,22),label,fill='#b6caff' if x == w else 'white',font=font,anchor='mm')
    return np.asarray(bar)


def frames(path,w,h,cx,cy):
    # Only one crop per video is held in memory. The same PTS-to-60 Hz
    # conversion is used for both windows, including long idle frames.
    crop = f'crop={w}:{h}:{cx-w//2}:{cy-h//2}:exact=1,fps={FPS},trim=start={START}'
    return sp.Popen(['ffmpeg','-v','error','-i',str(path),'-vf',crop,
                     '-frames:v',str(round(DURATION*FPS)),'-pix_fmt','rgb24','-f','rawvideo','-'],
                    stdout=sp.PIPE)


def render(folder, output, prefix, vertical, modes, report, pixels):
    name = 'Vertical' if vertical else 'Horizontal'
    w,h = (448,512) if vertical else (740,480)
    pitch = 323.1875 if vertical else 324.0
    movie = output / ('Carousel '+name+' Comparison.mp4')
    cmd = ['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24',
           '-s',f'{w*2}x{h+44}','-r',str(FPS),'-i','-','-c:v','libx264','-threads','4',
           '-crf','14','-preset','fast','-pix_fmt','yuv420p','-movflags','+faststart',str(movie)]
    with sp.Popen(cmd,stdin=sp.PIPE) as encoder:
        for suffix in modes:
            demo = ('carousel-vertical' if vertical else 'carousel-basic') + suffix
            web = folder / ('retina-'+demo+'.mp4')
            app = folder / (prefix+'-'+demo+'.mp4')
            first, second = read_log(web), read_log(app)
            a,b = (timeline(log['rows'],pitch) for log in [first,second])
            compare_motion(demo,a,b,report)
            title = header(w,name+'   ·   '+('Dark' if suffix else 'Light'))
            area = second['area']
            cx = round(area['x']+area['width']/2)
            cy = round(area['y']+area['height']/2+(0 if vertical else 32))
            # The Chrome toolbar and frame add 88 px above the 920 px page.
            with frames(web,w,h,720,548) as left, frames(app,w,h,cx,cy) as right:
                maes = []
                for n in range(round(DURATION*FPS)):
                    t = START+n/FPS
                    def pull(reader):
                        raw = reader.stdout.read(w*h*3)
                        return np.frombuffer(raw,dtype=np.uint8).reshape(h,w,3)
                    l,r = pull(left),pull(right)
                    encoder.stdin.write(np.vstack([title,np.hstack([l,r])]).tobytes())
                    if n%3 == 0:
                        difference = np.abs(l.astype(np.int16)-r)
                        control = difference[:, :w//2-148] if vertical else difference[-92:,w//2-150:w//2+150]
                        mae = difference.mean()
                        pixels.writerow([demo,round(t*1000),round(mae,3),round(control.mean(),3)])
                        if 1.7 <= t < 2.1: maes.append(mae)
                print(demo,'resting pixel MAE /255', round(float(np.mean(maes)),3),flush=True)
                if left.wait() or right.wait(): raise RuntimeError('decoding failed')
        encoder.stdin.close()
        if encoder.wait(): raise RuntimeError('encoding failed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('folder',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--prefix',default='native')
    parser.add_argument('--light-only',action='store_true')
    args = parser.parse_args()
    args.output.mkdir(exist_ok=True,parents=True)
    modes = [''] if args.light_only else ['','-dark']
    with (args.output/'Carousel Motion.csv').open('w') as data, (args.output/'Carousel Pixels.csv').open('w') as measurements:
        report = csv.writer(data)
        report.writerow(['demo','event','react_event_ms','loom_event_ms','event_relative_mae_pt',
                         'event_relative_p95_pt','rise_max_delta_pt','bud_max_delta','indicator_max_delta_pt',
                         'react_end_pt','loom_end_pt',
                         'event_delta_ms','raw_mae_pt','raw_p95_pt'])
        pixels = csv.writer(measurements)
        pixels.writerow(['demo','recording_ms','rgb_mae','controls_rgb_mae'])
        for vertical in [True,False]:
            render(args.folder,args.output,args.prefix,vertical,modes,report,pixels)
