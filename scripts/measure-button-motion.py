"""Measure Button animations in matching crops at the original recording times.

Each region covers the button and its shadow. For clear and link, probe a strip
below the text to measure the press and the return to resting luminance.
"""
from pathlib import Path
import argparse
import csv
import json
import runpy

import numpy as np

module = runpy.run_path(str(Path(__file__).with_name("compare-buttons.py")))
read = module["read"]
timeline = module["comparison_times"]
times = timeline[3:-3]
profiles = {
    "clear": [(0, .40, 2.59), (0, 2.6, 4.3)],
    "link": [(0, .40, 2.8)],
    "props": [(1, .4, 1.3), (6, 1, 1.85), (9, 1.5, 2.4), (14, 2, 2.8),
              (16, 2.5, 3.7), (17, 3.3, 4.3)],
    "pull": [(0, .4, 1.6), (1, 1.6, 3), (2, 3, 4.3)],
    "scrim": [(0, .4, 1.8), (1, 1.8, 4)],
    "corners": [(0, .4, 1.9), (1, 1.9, 4)],
    "tinted": [(i, t, t + .55) for i,t in enumerate([.38,.96,1.30,1.74,2.19,2.58,2.96,3.37])],
}


def circle_center(frame, box):
    """Estimate the visible dark-stage lens independently of the icon."""
    x = round(box['x'])-720+frame.shape[1]//2
    y = round(box['y'])-460+frame.shape[0]//2
    mask = frame[y-42:y+42,x-42:x+42].mean(2)>75
    center = []
    for axis in (0,1):
        # Require a chord of ten pixels to reject bright specks and grid lines.
        indices = np.flatnonzero(mask.sum(axis)>=10)
        # An adjacent pill can enter the outermost columns. Only use
        # the continuous run crossing the button's rest center.
        runs = np.split(indices,np.flatnonzero(np.diff(indices)>1)+1)
        indices = next((r for r in runs if 42 in r),None)
        if indices is None or not 42 <= np.ptp(indices)+1 <= 70:
            raise ValueError('Unreliable dark button silhouette')
        center.append(float(indices[0]+indices[-1]+1)*.5-42)
    return center


def track_circles(folder,tag,out):
    """Separate lens travel from icon offsets without changing the playback clock."""
    name='button-pull-dark'
    boxes = json.loads((folder/f'retina-{name}.json').read_text())
    read.__globals__.update(W=576,H=288)
    sources = [read(folder/f'{prefix}-{name}.mp4',center)
               for prefix,center in [('retina',(720,547)),(tag,(736,460))]]
    with (out/'Button Tracking.csv').open('w',newline='') as f:
        table = csv.writer(f)
        table.writerow(['button_index','time_ms','reference_pts','native_pts','raw_dx','raw_dy',
                        'lens_dx','lens_dy','relative_dx','relative_dy','correlation'])
        for index,begin,end in [(0,.88,1.45),(2,3.34,4.1)]:
            box = boxes[index]
            for t in times[(times>=begin)&(times<end)]:
                samples = [(ts[j],frames[j]) for ts,frames in sources
                           for j in [max(0,np.searchsorted(ts,t,side='right')-1)]]
                (ta,a),(tb,b)=samples
                dx,dy = np.subtract(circle_center(b,box),circle_center(a,box))
                raw = module['content_offset'](a,b,box)
                # Subtract only the measured silhouette translation. Keep
                # the original pixel comparison and both timestamps too.
                table.writerow([index,round(t*1000,2),ta,tb,*raw[:2],dx,dy,
                                raw[0]-dx,raw[1]-dy,raw[2]])


def play_rim_motion(web, app, box):
    """Measure the two axes independently using only the four outer edges.

    Compare gradients so the glass tint and stage luminance cannot move the
    apparent center. Averaging opposite rims cancels uniform press scaling.
    """
    x = round(box['x']) - 720 + web.shape[1]//2
    y = round(box['y']) - 460 + web.shape[0]//2
    w, h = round(box['width']/2), round(box['height']/2)

    def gradients(frame):
        horizontal = frame[y-7:y+10].mean(axis=(0,2))
        vertical = frame[:,x-19:x+30].mean(axis=(1,2))
        edges = np.stack((horizontal[x-w-22:x-w+16], horizontal[x+w-14:x+w+24],
                          vertical[y-h-23:y-h+15], vertical[y+h-15:y+h+23]))
        return np.diff(edges,axis=1)

    radius = 5
    ref = gradients(web)[:,radius:-radius]
    samples = np.lib.stride_tricks.sliding_window_view(gradients(app),ref.shape[1],axis=1)
    norm = np.linalg.norm(samples,axis=-1) * np.linalg.norm(ref,axis=-1)[:,None]
    corr = (samples*ref[:,None,:]).sum(-1) / np.maximum(1e-9,norm)
    peaks = corr.argmax(1)
    # Fit a parabola near an interior maximum for sub-pixel rim positions.
    i = np.arange(4)
    mid = corr[i,peaks]
    left = corr[i,np.maximum(peaks-1,0)]
    right = corr[i,np.minimum(peaks+1,2*radius)]
    delta = .5*(right-left)/np.maximum(2*mid-left-right,1e-9)
    clipped = (peaks==0) | (peaks==2*radius)
    moves = peaks + np.where(clipped,0,delta) - radius
    return moves.reshape(2,2).mean(1), mid.min(), bool(clipped.any())


def estimate_lens_shift(web, app, box, scene, theme, index):
    """Estimate the visible material's movement at large stage-space offsets.

    Use only the calibrated, high-contrast silhouettes. Palette-specific
    masks avoid treating a dark or transparent neighbor as a second button.
    Retain the full spread across cutoffs, especially for white on light gray.
    """
    if scene == 'pull' and index == 0 and not theme:
        levels = range(238, 245)
    elif scene == 'pull' and index in (0, 2) and theme:
        levels = (60, 70, 75, 80, 90)
    elif scene == 'scrim' and index == 1:
        levels = (70, 85, 100, 115, 130)
    elif scene == 'pull' and index == 2 and not theme:
        # The pressed microphone is translucent over the white ruler.
        levels = (35, 40, 45, 50, 55, 60, 65)
    elif theme and ((scene == 'props' and index == 16) or (scene == 'corners' and index == 1)):
        levels = (85, 100, 115, 130, 145)
    else:
        return ['', '', '']
    x = round(box['x']) - 720 + web.shape[1]//2
    y = round(box['y']) - 460 + web.shape[0]//2
    w, h = round(box['width']/2) + 16, round(box['height']/2) + 16
    xx, yy = np.meshgrid(np.arange(-w+.5, w), np.arange(-h+.5, h))
    flat = (box['width']-box['height'])/2
    inside = np.hypot(np.maximum(abs(xx)-flat, 0), yy) < 14

    def centers(frame):
        rgb = frame[y-h:y+h, x-w:x+w].astype(float)
        # The blue CTA stays above the violet and navy illustration in G and B.
        signal = np.minimum(rgb[:,:,1], rgb[:,:,2]-50) if scene == 'scrim' else rgb.mean(2)
        if scene == 'pull' and index == 2 and not theme:
            signal = 255 - signal
        weight = np.clip((signal - np.array(levels)[:,None,None] + 1.5)/3, 0, 1)
        weight[:,inside] = 1  # Exclude interior lettering from the mask.
        return np.array([np.average(z.ravel(), weights=mask.ravel())
                         for mask in weight for z in (xx, yy)]).reshape(-1, 2)

    motion = centers(app) - centers(web)
    return [round(float(v), 3) for v in (*np.median(motion, axis=0), np.ptp(motion, axis=0).max())]


def measure(folder, tag, scene, theme, rows, trace, alignment, play):
    name = 'button-' + scene + theme
    clip, w, h = module["scenes"][scene]
    start_frame = (len(timeline) if theme else 0) + 3
    read.__globals__.update(W=w, H=h)
    boxes = json.loads((folder / f'retina-{name}.json').read_text())
    sources, timestamps = [], []
    for prefix, x, y in [('retina',720,547),(tag,736,460)]:
        path = folder / f'{prefix}-{name}.mp4'
        stamps, frames = read(path,(x,y))
        if not module["covers_window"](path, stamps, times[-1]):
            raise ValueError('Incomplete recording: ' + prefix + '-' + name)
        timestamps.append(stamps)
        sources.append((frames, np.maximum(0, np.searchsorted(stamps,times,side='right')-1)))
    for i,start,end in profiles[scene]:
        box = boxes[i]
        cx = round(box['x']-720+w/2)
        cy = round(box['y']-460+h/2)
        dx,dy = round(box['width']/2)+10, round(box['height']/2)+8
        region = np.s_[max(0,cy-dy):cy+dy+15, max(0,cx-dx):cx+dx]
        active = (times>=start) & (times<end)
        a,b = [frames[indices[active],region[0],region[1]].astype(np.float32) for frames,indices in sources]
        diff = np.abs(a-b).mean((1,2,3))
        label = box.get('text') or str(i)
        rows.append([name,label,start,end,round(float(diff.mean()),3),round(float(np.quantile(diff,.95)),3)])
        for frame_index in np.flatnonzero(active):
            frames = [video[indices[frame_index]] for video,indices in sources]
            offset = module['content_offset'](*frames, box)
            ms = round(times[frame_index]*1000,1)
            pts = [ts[idx[frame_index]] for ts,(_,idx) in zip(timestamps,sources)]
            lens = ['', '', '']
            if max(abs(offset[0]), abs(offset[1])) > 1:
                lens = estimate_lens_shift(*frames, box, scene, theme, i)
            alignment.append([name,label,ms,*offset,*pts,clip,start_frame+frame_index,*lens])
            if scene=='clear':
                (dx,dy), score, clipped = play_rim_motion(*frames, box)
                play.append([name,ms,*pts,*offset[:2],dx,dy,offset[0]-dx,offset[1]-dy,
                             offset[2],score,int(clipped)])
        if scene not in ['link','clear'] or start>1:
            continue
        strip = np.s_[cy+11:cy+17,cx-22:cx+22]
        light = []
        for frames,indices in sources:
            rgb = frames[indices,strip[0],strip[1]].mean((1,2))
            light.append(rgb @ [.2126,.7152,.0722])
        for t,left,right in zip(times,*light):
            trace.append([name,round(1000*t,1),round(left,2),round(right,2)])


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('folder',type=Path)
    parser.add_argument('tag')
    parser.add_argument('out',type=Path)
    parser.add_argument('scenes',nargs='*')
    args=parser.parse_args()
    args.out.mkdir(exist_ok=True,parents=True)
    rows = [['demo','button','from_s','to_s','rgb_mae','p95_rgb_mae']]
    trace = [['demo','time_ms','reference_luma','loom_luma']]
    alignment = [['demo','button','time_ms','content_dx','content_dy','correlation',
                  'reference_pts','native_pts','comparison','comparison_frame',
                  'estimated_lens_dx','estimated_lens_dy','max_threshold_spread']]
    play = [['demo','time_ms','reference_pts','native_pts','raw_dx','raw_dy','lens_dx','lens_dy',
             'relative_dx','relative_dy','content_correlation','min_rim_correlation','search_limit']]
    if not args.scenes or 'pull' in args.scenes:
        track_circles(args.folder,args.tag,args.out)
    for scene in args.scenes or profiles:
        for theme in ['', '-dark']:
            measure(args.folder,args.tag,scene,theme,rows,trace,alignment,play)
    reports = [('Motion',rows),('Light',trace),('Alignment',alignment)]
    if len(play)>1:
        reports.append(('Play Tracking',play))
    for name,data in reports:
        with (args.out / ('Button '+name+'.csv')).open('w',newline='') as file:
            csv.writer(file).writerows(data)
