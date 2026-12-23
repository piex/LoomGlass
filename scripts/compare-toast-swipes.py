"""Record the displacement of each Toast region against the same timed gestures."""
import argparse
import csv
import json
from pathlib import Path
import runpy
import subprocess

import numpy as np

helpers = runpy.run_path(str(Path(__file__).with_name('compare-groups.py')))
read, header = helpers['read'], helpers['header']
W, H = 448, 176
read.__globals__.update(W=W, H=H)
SAMPLES = [1310, 1810, 2320, 2950]


def measure(folder, prefix, name):
    trace = json.loads((folder/f'{prefix}-{name}-trace.json').read_text())
    def sample(at):
        t, rect = min(trace, key=lambda row: abs(row[0]-at))
        if abs(t-at) > 50:
            raise ValueError(f'Missing sample at {at} in {prefix}-{name}')
        return rect
    if not sample(3100) or sample(3500):
        raise ValueError(f'Unexpected dismissal time in {prefix}-{name}')
    return np.array([sample(t) for t in SAMPLES], dtype=float)


def compare(folder, prefix, name, writer):
    web, app = [measure(folder, p, name) for p in ('retina', prefix)]
    delta = np.abs((app-app[0])-(web-web[0]))
    for t, ref, native, error in zip(SAMPLES, web, app, delta):
        writer.writerow([name, t, *np.round(np.r_[ref, native, error[:2]], 4)])
    print(name, 'max bounds error', round(abs(web-app).max(), 3),
          'max displacement error', round(delta[:, :2].max(), 3))
    if abs(web-app).max() > 1 or delta[:, :2].max() > 0.5:
        raise ValueError(f'Misaligned Toast in {name}')


def render(folder, prefix, dest, chrome_y):
    command = ['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgb24',
               '-s',f'{2*W}x{H+44}','-framerate','60','-i','-','-c:v','libx264',
               '-pix_fmt','yuv420p','-crf','14','-movflags','+faststart',
               dest/'Toast Gestures Comparison.mp4']
    with (dest/'Toast Gestures.csv').open('w', newline='') as stream, subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
        writer = csv.writer(stream)
        writer.writerow(['scene','ms','refCX','refCY','refW','refH','loomCX','loomCY','loomW','loomH','dxError','dyError'])
        for theme in ['light','dark']:
            for example, label in [('basic','Top right'),('types','Bottom right'),('custom','Message')]:
                name = 'toast-'+example+('-dark' if theme == 'dark' else '')
                compare(folder, prefix, name, writer)
                x = 720 if example == 'custom' else 1440-W//2
                y = H//2 if example == 'basic' else 912-H//2
                left = read(folder/f'retina-{name}.mp4',(x+1,y+chrome_y))
                right = read(folder/f'{prefix}-{name}.mp4',(x,y))
                bar = header(W, label+'  /  '+theme.title())
                for i in range(225):
                    frames = [pixels[max(0,pts.searchsorted(i/60,side='right')-1)] for pts,pixels in [left,right]]
                    encoder.stdin.write(np.vstack([bar,np.hstack(frames)]).tobytes())
        encoder.stdin.close()
        if encoder.wait():
            raise RuntimeError('Could not encode comparison')


def promise_times(folder, prefix, scene):
    events = json.loads((folder/f'{prefix}-{scene}-trace.json').read_text())
    result = []
    for at, state, label in [(750, 5, 'Photos uploaded'), (3600, 6, 'Upload failed'), (6600, 5, 'Photos uploaded')]:
        def matching(card, identifier, caption):
            status = card[4]
            return caption in status if isinstance(status, str) else status == identifier

        def first(after, before, identifier, caption):
            return next((t for t,cards in events if after <= t < before and
                         cards and matching(cards[0],identifier,caption)), None)
        pending = first(at,at+1500,4,'Uploading photos')
        success = first(at+1600,at+2500,state,label)
        if pending is None or success is None:
            raise ValueError(f'Missing loading or {label} state in {prefix}-{scene} at {at}')
        # An older successful upload may still be visible under Retry.
        # Only the front notification belongs to this promise.
        settled = [c for t,cards in events if at+2580 <= t <= at+2750
                   for c in cards[:1] if matching(c,state,label)]
        if not settled:
            raise ValueError(f'No settled {label} card in {prefix}-{scene} at {at}')
        height = np.median([c[3] for c in settled])
        result.append([pending,success,height])
    return np.array(result)


def render_promise(folder, prefix, dest, chrome_y):
    # The previous upload is still alive when the next one arrives. Keep
    # the complete lower corner on screen, including the older toast.
    inputs=[]
    with (dest/'Toast Promise.csv').open('w',newline='') as stream:
        writer=csv.writer(stream)
        writer.writerow(['scene','step','ref_loading_ms','ref_result_ms','ref_height',
                         'loom_loading_ms','loom_result_ms','loom_height','result_delta_ms','height_delta'])
        for dark in [False,True]:
            mode='toast-promise'+('-dark' if dark else '')
            left,right=[promise_times(folder,p,mode) for p in ['retina',prefix]]
            for state,a,b in zip(['success','failure','retry'],left,right):
                writer.writerow([mode,state,*np.round([*a,*b,b[1]-a[1],b[2]-a[2]],3)])
            inputs.append((mode,header(W,'Promise  /  '+('Dark' if dark else 'Light'))))
    command = ['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgb24',
               '-s',f'{2*W}x{H+44}','-framerate','60','-i','-','-c:v','libx264',
               '-pix_fmt','yuv420p','-crf','14','-movflags','+faststart',
               dest/'Toast Promise Comparison.mp4']
    with subprocess.Popen(command,stdin=subprocess.PIPE) as encoder:
        for name,bar in inputs:
            x,y = 1440-W//2,912-H//2
            pair=[read(folder/f'retina-{name}.mp4',(x+1,y+chrome_y)),
                  read(folder/f'{prefix}-{name}.mp4',(x,y))]
            for i in range(570):
                frames=[pixels[max(0,pts.searchsorted(i/60,side='right')-1)] for pts,pixels in pair]
                encoder.stdin.write(np.vstack([bar,np.hstack(frames)]).tobytes())
        encoder.stdin.close()
        if encoder.wait():
            raise RuntimeError('Could not encode Promise comparison')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    parser.add_argument('--prefix',default='native')
    parser.add_argument('--dest',type=Path,default=Path('dist'))
    parser.add_argument('--chrome-y',type=int,default=87,help='Y of Chrome viewport top')
    parser.add_argument('--promise',action='store_true',help='Compare two uploads and a retry in both themes')
    args = parser.parse_args()
    args.dest.mkdir(parents=True,exist_ok=True)
    (render_promise if args.promise else render)(args.folder,args.prefix,args.dest,args.chrome_y)
