"""Compare control recordings at their original speed.

Input files include a 1440 x 920 CSS-pixel Chrome viewport and a 1440 x 920
Loom window. Record both on the same Retina screen without a cursor overlay.
The time base is recording start. There is no per-gesture time adjustment.
"""
import argparse
import csv
import json
from pathlib import Path
import subprocess

import numpy as np
from PIL import Image, ImageDraw, ImageFont


W, H = 256, 224
FPS = 60


def read(path, center):
    probe = json.loads(subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries',
        'stream=width,height,duration:frame=best_effort_timestamp_time', '-of', 'json', path]))
    info = probe['streams'][0]
    if int(info['width']) not in (1440, 1442):
        raise ValueError(f'Unexpected window width in {path}')
    pts = np.array([float(frame['best_effort_timestamp_time']) for frame in probe['frames']])
    if not len(pts) or np.any(np.diff(pts) < 0):
        raise ValueError(f'Invalid frame timestamps in {path}')
    cx, cy = center
    # Decode exactly one RGB crop per input frame, even across long static holds.
    command = ['ffmpeg', '-v', 'error', '-i', path, '-vf',
               f'crop={W}:{H}:{cx-W//2}:{cy-H//2}:exact=1,settb=1/60,setpts=N',
               '-enc_time_base', 'filter', '-fps_mode', 'passthrough',
               '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-']
    pixels = np.frombuffer(subprocess.check_output(command), np.uint8).reshape(len(pts), H, W, 3)
    return pts, pixels


def measure_search_flow(args, mode, web_times, web_frames, app_times, app_frames):
    # The trace describes layout. Measure the animation independently in
    # the two movies, ignoring the blinking caret and the 14 px fade.
    web = json.loads((args.folder / f'{args.reference}-{mode}-flow.json').read_text())
    native = json.loads((args.folder / f'{args.native}-{mode}.trace.json').read_text())
    for platform, times, frames, trace in [('React', web_times, web_frames, web),
                                           ('Loom', app_times, app_frames, native)]:
        samples = [row for row in trace if 4000 <= row['ms'] <= 7000]
        if not samples or any(abs(s['width']-170) > 0.5 for s in samples):
            raise ValueError(f'{mode} unexpected {platform} editor width')
        active = [s for s in trace if s.get('period') or s.get('age')]
        if not active:
            raise ValueError(f'{mode} missing {platform} scrolling text')
        # The text starts 45 px inside the 448 px glass host.
        x, y = W//2-224+45, H//2
        stamps = np.searchsorted(times, [4.1,5.1,6.1,7.1])
        for a,b in zip(stamps, stamps[1:]):
            def ink(i, dx):
                region = frames[i,y-9:y+10,x+18+dx:x+92+dx].mean(axis=2)
                return (region-region.mean()) / max(1.0, region.std())
            target = ink(b, 0)
            score = [np.mean(target*ink(a,d)) for d in range(60)]
            travel = int(np.argmax(score))
            speed = travel/(times[b]-times[a])
            if score[travel] < 0.7 or abs(speed-44) > 3:
                raise ValueError(f'{mode} {platform} at {times[a]}s, {speed:.2f} px/s, correlation {score[travel]:.3f}')
            args.flows.append([mode,platform,round(active[0]['ms']),samples[0]['width'],
                               times[a],times[b],travel,round(speed,3),round(score[travel],4)])


def check_cart_edge(times, frames, mode):
    """Catch a flat cut through the blue droplet while its host view shrinks."""
    rgb = frames[:, H//2-40:H//2+40]
    blue = rgb[..., 2].astype(np.int16) - rgb[..., 0] > 68
    if not blue[0].any():
        raise ValueError(f'Missing blue cart button in {mode}')
    # A rounded end only intersects a few rows in its outermost pixel column.
    # Compare every encoded frame, including those between the 60 Hz samples.
    right = np.where(blue.any(axis=2), W - 1 - np.argmax(blue[:, :, ::-1], axis=2), -1)
    height = ((right >= 0) & (right == right.max(axis=1)[:, None])).sum(axis=1)
    peak = height.argmax()
    if height[peak] >= 32:  # Two thirds of the 48 pt button, well above the reference's 22 pt.
        raise ValueError(f'Clipped cart edge in {mode} at {times[peak]:.3f}s ({height[peak]} rows)')


def measure_action_bounds(args, mode, react, loom, react_done, loom_done):
    """Keep absolute and state-relative timing separate. A recording that
    reached pending late still reports that latency in both of its rows."""
    if mode.startswith('sweep-options'):
        return
    def first_pending(trace):
        return next(r['ms'] for r in trace if r.get('phase') == 1 or r.get('state') == 'pending')
    def bounds(trace, times):
        stamps = [r['ms'] for r in trace]
        if stamps[-1] < times[-1] or stamps[0] > times[0]:
            raise ValueError(f'{mode} trace does not cover the measurement')
        return np.stack([np.interp(times,stamps,[r[k] for r in trace]) for k in ('w','h')],axis=1)
    files = [args.folder/f'{prefix}-{mode}-input.json' for prefix in [args.reference,args.native]]
    if all(f.is_file() for f in files):
        # Pending can reach the React host well before the next rAF sample.
        # Keep the event delivery, state commit and readout clocks separate.
        rows=[]
        for path, trace in zip(files,[react,loom]):
            events=json.loads(path.read_text())
            def at(kind):
                return next(r['ms'] for r in events if r['type']==kind)
            down, up, commit = at('pointerdown'), at('pointerup'), at('pending')
            first=first_pending(trace)
            if not (down < up <= commit and commit <= first+2.0):
                raise ValueError(f'Invalid input timestamps for {path}')
            rows.extend([down,up,commit,first,commit-up,first-commit])
        args.action_input.append([mode,*np.round(rows,3)])
        for phase, code in [('pending',1),('success',2)]:
            for engine,trace in [('React',react),('Loom',loom)]:
                values=np.asarray([[r['labelLeft'],r['labelY'],r['labelWidth']] for r in trace if
                                   (r.get('phase')==code or r.get('state')==phase) and 'labelLeft' in r])
                if not len(values):
                    raise ValueError(f'{mode} missing {engine} {phase} caption')
                center=np.median(values,axis=0)
                args.caption_offsets.append([mode,phase,engine,len(values),*np.round(center,3),
                    round(float(abs(values[:,0]-24).max()),3),round(float(abs(values[:,1]).max()),3)])
    for phase, a, b, span in [
        ('pending',first_pending(react),first_pending(loom),550),
        ('success',react_done,loom_done,1600)
    ]:
        t = np.arange(0,span+1,10)
        left, right = bounds(react,t+a), bounds(loom,t+b)
        relative = np.abs(left-right)
        raw = np.abs(left-bounds(loom,t+a))
        args.action_bounds.append([mode, phase, round(a,2), round(b,2), round(b-a,2), span,
                                   *np.round(raw.mean(axis=0),3), *np.round(relative.mean(axis=0),3),
                                   *np.round(np.percentile(relative,95,axis=0),3),
                                   round(left[-1,0],3),round(right[-1,0],3)])
        if abs(left[-1,0]-right[-1,0]) > 1:
            raise ValueError(f'{mode} {phase} settled width changed by more than 1 pt')


def measure_wave_states(args, mode, start, ref_pts, loom_pts):
    """State traces describe the logical turn. Movie timestamps independently
    check the pace from the first press through the crest, including cold starts."""
    files = [args.folder / f'{prefix}-{mode}-wave.json' for prefix in (args.reference, args.native)]
    if not all(f.exists() for f in files):
        return
    react, loom = [json.loads(f.read_text()) for f in files]
    def state(trace, predicate):
        return next(round(v['ms'], 2) for v in trace if predicate(v))
    press = 2.070 if mode.startswith('sweep-options') else 0.720
    def max_gap(pts):
        # Clip static holds at the edges of the measured interval.
        inside = pts[(pts > press) & (pts < start + 0.85)]
        gaps = np.diff(np.r_[press, inside, start + 0.85])
        return round(1000 * float(gaps.max()), 2)
    first = state(react, lambda v: v.get('visible', 0) > 0)
    second = state(loom, lambda v: v['visible'] > 0)
    react_done = state(react, lambda v: v.get('state') == 'success' or v.get('page2'))
    loom_done = state(loom, lambda v: v['phase'] == 2)
    lasts, intervals = [], []
    for trace, t in [(react, first), (loom, second)]:
        end = state(trace, lambda v: v['ms'] > t + 1000 and v['visible'] == 0)
        lasts.append(round(end - t, 2))
        # A still movie can hold a frame while the app continues to tick.
        # The state trace also catches a stall near the fading rim, long
        # after the movie's first peak. Keep both observations in the CSV.
        start_ms = press * 1000
        stamps = [v['ms'] for v in trace if start_ms < v['ms'] < end]
        intervals.append(round(float(np.diff([start_ms, *stamps, end]).max()), 2))
    if max(intervals) > 150:
        raise ValueError(f'{mode} state clock stalled between press and the end of the wave: {intervals} ms')
    gaps = [max_gap(pts) for pts in (ref_pts, loom_pts)]
    if max(gaps) > 150:
        raise ValueError(f'{mode} has a long movie gap during the wave: {gaps} ms')
    if abs(lasts[0] - lasts[1]) > 120:
        raise ValueError(f'{mode} wave durations differ: {lasts} ms')
    measure_action_bounds(args, mode, react, loom, react_done, loom_done)
    args.wave_states.append([mode, react_done, loom_done, first, second, *lasts, *gaps, *intervals])


def sweep_rule(times, movie, dark):
    """Measure straight, single-pixel horizontal ink independently of its y
    displacement. The link is below the glyphs except during the large bend.
    A high peak alone can be text, so report the median and onset as well."""
    h, w = movie.shape[1:3]
    rows = movie[:, h//2+65:h//2+91, w//2-44:w//2+44].mean(axis=(2,3))
    contrast = (rows[:,1:-1] - (rows[:,:-2] + rows[:,2:]) / 2) * (1 if dark else -1)
    settled = np.median(contrast[(times >= 3.8) & (times <= 5.6),0])
    if not np.isfinite(settled) or settled < 40:
        raise ValueError('Expected an underline at rest')
    sampled = np.searchsorted(times, np.arange(1.88,2.19,1/60),side='right')-1
    strength = contrast[sampled].max(axis=1)
    # Find the start of sustained coverage at the settled row. Use the actual
    # presentation timestamps, so a held frame has its recorded duration.
    interval = (times >= 1.80) & (times <= 3.40)
    early = np.flatnonzero(interval & (contrast[:,0] < 0.5*settled))
    if not len(early) or early[-1]+1 >= len(times) or times[early[-1]+1] > 3.4:
        raise ValueError('Missing transition to the live underline')
    return [round(float(n),2) for n in (np.median(strength), np.max(strength), settled,
            times[early[-1]+1]*1000)]


def measure_wave_letters(args, mode, ref_t, ref, app_t, app):
    """Two stable moments on either side of the sweep. Compare the full
    text row without alignment first. Report any best-fit offset separately."""
    if not mode.startswith('sweep-basic'):
        return
    h, w = ref.shape[1:3]
    dark = mode.endswith('-dark')
    args.wave_rules.append([mode, *sweep_rule(ref_t, ref, dark), *sweep_rule(app_t, app, dark)])
    for phase, when in [('order', 0.22), ('paid', 5.95)]:
        i = max(0, np.searchsorted(ref_t, when, side='right') - 1)
        j = max(0, np.searchsorted(app_t, when, side='right') - 1)
        for region, top, bottom, radius in [('amount', -91, -47, 62), ('caption', 48, 73, 94)]:
            mask = np.zeros((h,w), dtype=bool)
            mask[h//2+top:h//2+bottom, w//2-radius:w//2+radius] = True
            a, b = ref[i], app[j]
            error = np.abs(a[mask].astype(np.int16) - b[mask]).mean()
            dx,dy,best = resting_offset(a,b,mask)
            args.wave_letters.append([mode, phase, region, when, ref_t[i], app_t[j], dx, dy, round(float(error),3), best])
            if max(abs(dx),abs(dy)) > 1:
                raise ValueError(f'{mode} {phase} {region} displaced by ({dx},{dy}) pt')


def measure_wave_color(args, mode, y, ref_t, ref, app_t, app):
    """Verify the button's settled fill while it is nested in the wave.
    Use a 40×6 pt band above the text, away from the rim. Sample by presentation
    time so idle frames need not be duplicated by the recorder."""
    x = ref.shape[2] // 2
    stamps = np.arange(3.8, 5.21, 1/30)
    def sample(t, frames):
        indices = np.searchsorted(t, stamps, side='right') - 1
        if t[-1] < stamps[-1] or indices.min() < 0:
            raise ValueError('No settled fill sample for ' + mode)
        return np.mean(frames[indices,y-16:y-10,x-20:x+20,:],axis=(1,2))
    left, right = sample(ref_t, ref), sample(app_t, app)
    delta = np.abs(left-right).mean(axis=0)
    args.wave_color.append([mode, *np.round(left.mean(axis=0),2),
                            *np.round(right.mean(axis=0),2), *np.round(delta,2)])
    # Interpreting display-gamut bytes as sRGB a second time can change red
    # by 15–25 levels. Leave room for rounding and video compression.
    if delta.max() > 10:
        raise ValueError(f'{mode} nested button colour drift: {delta.round(2)}')


def wave_peak(times, frames, start):
    """Time of highest mean channel range around the button after the gather."""
    choose = (times >= start) & (times < start + 0.9)
    if not choose.any():
        raise ValueError(f'Missing frames for the wave starting at {start}s')
    area = np.ones((H, W), dtype=bool)
    area[H//2-64:H//2+40, W//2-148:W//2+148] = False
    pixels = frames[choose][:, area]
    amount = (pixels.max(axis=2) - pixels.min(axis=2)).mean(axis=1)
    return times[choose][amount.argmax()]


def masks(switch, colors):
    # Fixed, equal masks for the two windows. The measured reference bounding
    # boxes are in stage coordinates. A displaced native control stays displaced.
    controls = np.zeros((H, W), bool)
    labels = controls.copy()
    x = W//2 - (28 if colors else (62 if switch else 74))
    h, w = (24, 41) if switch else (18, 18)
    dy = 48 if switch else 42
    centers = [H//2 + round(dy*(i-1.5)) for i in range(4)] if colors else (
        [H//2] if switch else [H//2-19, H//2+19])
    for y in centers:
        left = x + (44 if switch else 23)
        controls[y-h:y+h, x-w:x+w] = True
        height = 21 if switch and not colors else 12
        labels[y-height:y+height, left-1:left+(47 if colors else (114 if switch else 138))] = True
    return controls, labels


def resting_offset(reference, native, mask):
    """Measure the apparent translation at rest without shifting the exported frames."""
    y, x = np.nonzero(mask)
    fixed = reference[y, x].astype(np.int16)
    errors = [(np.abs(fixed - native[y + dy, x + dx]).mean(), dx, dy)
              for dx in range(-3, 4) for dy in range(-3, 4)]
    error, dx, dy = min(errors)
    return dx, dy, round(float(error), 3)


def content_offset(web, app, box):
    """Match the text and icon against the reference in stage coordinates."""
    cx = round(box['x']) - 720 + web.shape[1]//2
    cy = round(box['y']) - 460 + web.shape[0]//2
    w = int(box['width']/2) - 12
    h = min(11, int(box['height']/2)-6)
    search = 5

    def detail(frame, margin):
        # Subtract a local mean to suppress the tint ramp and photo backdrop.
        dx, dy = w + margin + 3, h + margin + 3
        patch = frame[cy-dy:cy+dy, cx-dx:cx+dx].mean(axis=2)
        windows = np.lib.stride_tricks.sliding_window_view(patch,(7,7))
        return patch[3:-3,3:-3] - windows.mean(axis=(-2,-1))

    ref = detail(web, 0)
    samples = np.lib.stride_tricks.sliding_window_view(detail(app, search),ref.shape)
    norm = np.linalg.norm(samples,axis=(-2,-1)) * np.linalg.norm(ref)
    score = (samples*ref).sum(axis=(-2,-1))/np.maximum(norm, 1e-9)
    y,x = np.unravel_index(score.argmax(),score.shape)
    return int(x)-search, int(y)-search, round(float(score[y,x]),3)


def check_confirmation(name, compact, ta, a, tb, b, report):
    """Measure stationary content in the same viewport as the full motion comparison."""
    for tag, pts in [('Chrome',ta),('Loom',tb)]:
        if np.max(np.diff(pts)) > .15:
            raise ValueError(f'{name}: {tag} capture has a gap over 150 ms')

    def pair(t):
        return (frames[np.searchsorted(ts,t,side='right')-1] for ts,frames in ((ta,a),(tb,b)))

    y = 138 if compact else 192
    samples = [('thumb', .3, 104 if compact else 88, y, 60),
               ('label', .3, 232, y, 84 if compact else 152),
               ('sending' if compact else 'stopped', 3.58, 163 if compact else 177, y, 112),
               ('status', 4.6, 182 if compact else 179, y, 104),
               ('check', 4.6, 264 if compact else 280, y, 56),
               ('reset', 7.99, 232, y, 84 if compact else 152)]
    if not compact:
        samples.append(('snooze', .30, 184, 84, 104))
    for label,t,x,cy,w in samples:
        box = dict(x=720+x-W//2, y=460+cy-H//2, width=w, height=40)
        dx,dy,score = content_offset(*pair(t),box)
        report.append([name,label,t,dx,dy,score,'',''])
        if dx or dy or score < .80:
            raise ValueError(f'{name} {label} at {t}s: {(dx,dy,score)}')
    if compact:
        return
    # Upper half of the held thumb, below Snooze. The inner band distinguishes
    # a soft reflection from an equally bright stripe confined to the rim.
    for t in (1.3,1.33,1.39):
        def orange(frame):
            lens = frame[138:184].astype(np.int16)
            return np.maximum(0,lens[:,:,0]-lens[:,:,2])
        ref,app = map(orange,pair(t))
        for region,start in [('reflection',0),('inner band',25)]:
            left,right = ref[start:].sum(),app[start:].sum()
            report.append([name,region,t,'','','',left,right])
            if left < 1000 or abs(right-left) > (.25 if start else .15)*left:
                raise ValueError(f'{name} {region} at {t}s: {left} vs {right}')


def confirmation_masks(compact):
    track = np.zeros((H, W), bool)
    status = track.copy()
    cx, cy = W//2, H//2 + (0 if compact else 54)
    track[cy-62:cy+80, cx-166:cx+166] = True
    status[cy-18:cy+18, cx-136:cx+136] = True
    return track, status


def slider_masks(colors):
    controls = np.zeros((H, W), bool)
    labels = controls.copy()
    for center in ([93*(i-1.5) for i in range(4)] if colors else [0]):
        cy = round(H/2 + center + 13.75)
        controls[cy-25:cy+38, 18:W-18] = True
        labels[cy-39:cy-25, 28:W-28] = True
    return controls, labels


def tab_ink_level(timestamps, ink, a, b):
    samples = ink[(timestamps >= a) & (timestamps < b)]
    if not len(samples):
        # No refresh in a static interval. Use the frame still on screen.
        return ink[max(0, np.searchsorted(timestamps, a, side='right')-1)]
    return float(np.median(samples))


def tab_selection_ink(mode, timestamps, frames):
    """Check the selected text drawn by the glass canvas, independently of hover."""
    dark = mode.endswith('-dark')
    values = []
    # Day settles after the two quick taps and remains selected on cancellation.
    # Week is selected at the end of the drag. Both should stand out more than
    # the same text outside the lens, in the direction specified by the theme.
    for label, dx, idle, selected in (
            ('Day', -110, (.12, .45), ((1.91, 2.06), (2.94, 3.14))),
            ('Week', -42, (2.94, 3.14), ((6.18, 6.40),))):
        x = W//2 + dx
        region = frames[:, H//2+58:H//2+74, x-17:x+17].mean(3)
        ink = np.quantile(region, .955 if dark else .045, axis=(1, 2))
        base = tab_ink_level(timestamps, ink, *idle)
        for interval in selected:
            active = tab_ink_level(timestamps, ink, *interval)
            if (1 if dark else -1) * (active - base) < 30:
                raise ValueError(f'{mode} {label} selected ink at {interval} has the wrong contrast '
                                 f'({base:.1f} to {active:.1f}). Check the theme before mounting React.')
        values.append(ink)
    return values


def tab_year_ink(mode, timestamps, frames):
    """Use only the ink of the Year label, outside the resting Day lens.

    Sample each original presentation time once. The edges of the letters
    are anti-aliased, so use a population quantile instead of a single peak.
    """
    dark = mode.endswith('-dark')
    region = frames[:, H//2+58:H//2+74, W//2+86:W//2+127].mean(3)
    ink = np.quantile(region, .955 if dark else .045, axis=(1,2))

    def level(a, b):
        return tab_ink_level(timestamps, ink, a, b)

    # Between two taps select Day. After a hold on Year the pointer leaves
    # the track at 2480 ms. Its button stays down until 2610 ms.
    idle, held, outside = level(1.91, 2.06), level(2.24, 2.44), level(2.54, 2.60)
    sign = 1 if dark else -1
    if sign*(held-idle) < 30 or sign*(held-outside) < 30:
        raise ValueError(f'{mode} Year ink missing hover or release while dragging: {idle}, {held}, {outside}')
    return ink


def tab_masks(mode):
    # Fixed regions separate the moving lens from changes in the demo content.
    control = np.zeros((H, W), bool)
    content = control.copy()
    if mode == 'tabs-vertical':
        control[22:244, 19:157] = True
        content[28:228, 164:366] = True
    else:
        cy = H//2 + (76 if mode == 'tabs-icons' else 66)
        control[cy-34:cy+50, 32:352] = True
        content[16:cy-36, 48:336] = True
    return control, content


def measure_pull(args, mode):
    """Compare the transformed host rectangles at common times after capture starts."""
    def positions(path):
        rows = json.loads(path.read_text())
        if any(len(row) > 5 and row[5] != 'idle' for row in rows):
            raise ValueError(f'Unexpected action during pull in {path}')
        trace = np.array([row[:5] for row in rows], dtype=float)
        if trace[-1, 0] < 8200 or np.any(np.diff(trace[:, 0]) < 0):
            raise ValueError(f'Invalid trace timestamps in {path}')
        # The two stages have different horizontal origins.
        trace[:, 1:3] -= trace[0, 1:3].copy()
        return np.stack([np.interp(times, trace[:, 0], column) for column in trace.T[1:]], axis=1)

    times = np.arange(0, 8201, 10)
    ref = positions(args.folder / f'{args.reference}-{mode}-trace.json')
    app = positions(args.folder / f'{args.native}-{mode}.trace.json')
    for t in (2100, 4500, 5700):
        if np.max(np.abs(ref[t//10] - app[t//10])) > 0.5:
            raise ValueError(f'Pull did not reach its target in {mode} at {t} ms')
    for time, a, b in zip(times, ref, app):
        args.trajectories.append([mode, time, *np.round(a, 4), *np.round(b, 4)])
    print(mode, 'mean absolute error x/y/w/h', np.abs(ref-app).mean(axis=0).round(3))


def title_bar(name, variant):
    image = Image.new('RGB', (4*W, 52), '#17171b')
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', 18)
    for x, label in [(158, 'Reference  /  Chrome'), (4*W-158, 'Loom  /  macOS')]:
        draw.text((x, 26), label, fill='white', anchor='mm', font=font)
    draw.text((2*W, 26), name.title() + '   ·   ' + variant, fill='#b6caff', anchor='mm', font=font)
    return np.array(image)


def export(args, name, out):
    switch = name == 'switch'
    command = ['ffmpeg', '-y', '-v', 'error', '-f', 'rawvideo', '-pix_fmt', 'rgb24',
               '-s', f'{4*W}x{2*H+52}', '-r', str(FPS), '-i', '-', '-c:v', 'libx264',
               '-crf', '14', '-preset', 'fast', '-pix_fmt', 'yuv420p', '-movflags', '+faststart',
               args.output / (name.title() + ' Comparison.mp4')]
    with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
        variants = [('', 'Light'), ('-dark', 'Dark'), ('-colors', 'Colors')]
        if args.accordion:
            variants = ([('-tiles','Light'), ('-tiles-dark','Dark')] if name == 'accordion tiles' else
                        [('-basic','Light'), ('-basic-dark','Dark')])
        if args.actions:
            variants = [('-basic', 'Light'), ('-basic-dark', 'Dark')]
            if name == 'action pull':
                variants = [('action-button-pull','Deploy'), ('action-button-pull-dark','Deploy · Dark'),
                            ('sweep-pull','Pay'), ('sweep-pull-dark','Pay · Dark')]
            if name == 'wave options':
                variants = [('-options','Left · Sunset'), ('-options-dark','Button · Candy')]
            if name == 'action button':
                variants = [('-basic','Deploy'), ('-reset','Reset & retry'),
                            ('-basic-dark','Deploy · Dark'), ('-reset-dark','Reset & retry · Dark')]
        if args.fields:
            base = '' if name == 'search flow' else '-basic'
            variants = [(base, 'Light'), (base+'-dark', 'Dark')]
        if args.tabs:
            variants = [('-basic', 'Range'), ('-basic-dark', 'Range · Dark'), ('-hold', 'Hold & cancel'),
                        ('-icons', 'Layout'), ('-vertical', 'Tools')]
            if (args.folder / f'{args.reference}-tabs-icons-dark.mp4').is_file():
                variants += [('-hold-dark', 'Hold & cancel · Dark'), ('-icons-dark', 'Layout · Dark'),
                             ('-vertical-dark', 'Tools · Dark')]
        if args.confirmation:
            variants = [('-mirror', 'Stop'), ('-compact', 'Send'), ('-mirror-dark', 'Stop · Dark'),
                        ('-compact-dark', 'Send · Dark')]
        if args.slider or (name in ('switch', 'checkbox') and
                           (args.folder / f'{args.reference}-{name}-colors-dark.mp4').is_file()):
            variants.append(('-colors-dark', 'Colors · Dark'))
        for suffix, label in variants:
            mode = ('search-flow' if name == 'search flow' else name) + suffix
            web_x, loom_x = 720, 736
            if args.actions:
                mode = ('sweep' if name == 'wave options' else name.replace(' ', '-')) + suffix
                if name == 'action pull':
                    mode = suffix
                    measure_pull(args, mode)
                deploy = mode.startswith('action-button')
                controls = np.zeros((H, W),bool)
                dy = -22 if deploy and 'reset' not in suffix else 0
                dx = 228 if 'reset' in suffix else 146 if deploy else 100
                y = H//2 + dy
                controls[y-36:y+36, W//2-dx:W//2+dx] = True
                labels = ~controls
            elif args.accordion:
                mode = 'accordion' + suffix
                controls = np.zeros((H, W),bool)
                if 'tiles' in suffix:
                    controls[H//2-176:H//2+176,64:-64] = True
                else:
                    controls[64:-64,76:476] = True
                labels = ~controls
            elif args.fields:
                controls = np.zeros((H,W),bool)
                labels = controls.copy()
                controls[H//2-32:H//2+32,W//2-236:W//2+236] = True
                if name == 'input':
                    labels[H//2+32:H//2+88,W//2-224:W//2+96] = True
                else:
                    labels[H//2+32:H//2+228,W//2-224:W//2+224] = True
            elif args.confirmation:
                mode = 'slide-to-confirm' + suffix
                compact = 'compact' in suffix
                controls, labels = confirmation_masks(compact)
                # Anchor each recording to its stationary track before input.
                # This keeps the close-up independent of the alarm clock column.
                web_x = round(json.loads((args.folder / f'{args.reference}-{mode}.json').read_text())[0]['x'])
                start = json.loads((args.folder / f'{args.native}-{mode}.json').read_text())[0]['x']
                loom_x = round(start + (80 if compact else 96))
            elif args.slider:
                mode = 'range-' + mode
                controls, labels = slider_masks('colors' in suffix)
            elif args.tabs:
                controls, labels = tab_masks(mode.removesuffix('-dark'))
            else:
                controls, labels = masks(switch, 'colors' in suffix)
            bar = title_bar(name, label)
            ref_t, ref = read(args.folder / f'{args.reference}-{mode}.mp4', (web_x, args.chrome_y))
            app_t, app = read(args.folder / f'{args.native}-{mode}.mp4', (loom_x, 460))
            tab_ink = []
            if mode in ('tabs-basic','tabs-basic-dark'):
                for t, frames in ((ref_t, ref), (app_t, app)):
                    tab_ink.append([*tab_selection_ink(mode, t, frames), tab_year_ink(mode, t, frames)])
            if name == 'search flow':
                measure_search_flow(args, mode, ref_t, ref, app_t, app)
            if args.confirmation:
                check_confirmation(mode,compact,ref_t,ref,app_t,app,args.confirm_checks)
            if name in ('switch', 'checkbox'):
                # Both gesture scripts wait until 605 ms before moving the pointer.
                a = ref[np.searchsorted(ref_t, 0.22)]
                b = app[np.searchsorted(app_t, 0.22)]
                for region, mask in [('control', controls), ('label', labels)]:
                    args.offsets.append([mode, region, *resting_offset(a, b, mask)])
            if args.accordion and 'basic' in suffix:
                # The grid at the right is exposed until the first click. A nested
                # effect previously captured a flat background instead of the pills.
                def contrast(pixels):
                    return pixels[0,208:320,328:456,1].std()
                if contrast(app) < contrast(ref) * 0.5:
                    raise ValueError(f'Missing initial glass background in {mode}')
            if args.actions and name == 'action button' and 'reset' in suffix:
                check_cart_edge(app_t, app, mode)
            if args.actions and name != 'action pull' and 'reset' not in suffix:
                # Button-triggered sweeps (3.4.17) wait for the promise,
                # then run the wave's own anticipation, even when work was short.
                work = 0.3 if name == 'wave options' else 1.4 if deploy else 0.6
                anticipate = 0.5 if mode == 'sweep-options' else 0.25
                start = (2.230 if name == 'wave options' else 0.880) + work + anticipate
                measure_wave_states(args, mode, start, ref_t, app_t)
                if name != 'wave options':
                    measure_wave_color(args, mode, y, ref_t, ref, app_t, app)
                    measure_wave_letters(args, mode, ref_t, ref, app_t, app)
                reference_peak = wave_peak(ref_t, ref, start)
                native_peak = wave_peak(app_t, app, start)
                delta = round(1000 * (native_peak - reference_peak))
                args.waves.append([mode, reference_peak, native_peak, delta])
                print(mode, 'wave peak delta (ms)', delta)
            seconds = 6.8 if args.tabs else (5.4 if switch and 'colors' not in suffix else 4.0)
            if args.slider:
                seconds = 4.3 if 'colors' in suffix else 6.0
            if args.accordion or args.actions or args.fields or args.confirmation:
                seconds = 8.3
            if min(app_t[-1], ref_t[-1]) < seconds - 0.5:
                raise ValueError(f'Truncated recording for {mode}')
            errors = []
            for t in np.arange(round(seconds * FPS)) / FPS:
                i = max(0, np.searchsorted(ref_t, t, side='right') - 1)
                j = max(0, np.searchsorted(app_t, t, side='right') - 1)
                diff = np.abs(ref[i].astype(np.int16) - app[j])
                edge = diff[controls].mean()
                ink = diff[labels].mean()
                errors.append((edge, ink))
                row = [mode, f'{t:.6f}', ref_t[i], app_t[j], f'{edge:.3f}', f'{ink:.3f}']
                if args.tabs:
                    if tab_ink:
                        for web, native in zip(*tab_ink):
                            row.extend([round(web[i],2), round(native[j],2)])
                    else:
                        row.extend([''] * 6)
                out.writerow(row)
                pair = Image.fromarray(np.hstack((ref[i],app[j]))).resize((4*W, 2*H), Image.Resampling.BICUBIC)
                encoder.stdin.write(bar.tobytes())
                encoder.stdin.write(pair.tobytes())
            control_error, label_error = np.mean(errors, axis=0)
            print(mode, 'control MAE', round(control_error, 2), 'content MAE' if args.accordion or args.actions or args.tabs or args.fields else 'label MAE', round(label_error, 2))
        encoder.stdin.close()
    if encoder.returncode:
        raise RuntimeError('Video export failed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path)
    family = parser.add_mutually_exclusive_group()
    family.add_argument('--accordion', action='store_true', help='Compare pill expansion, navigation and FAQ tiles')
    family.add_argument('--actions', action='store_true', help='Compare deployment, retries, payment and wave settings')
    family.add_argument('--fields', action='store_true', help='Compare Input and Search in both themes')
    family.add_argument('--confirmation', action='store_true', help='Compare stop and send in both themes')
    family.add_argument('--slider', action='store_true', help='Compare brightness and colors in both themes')
    family.add_argument('--tabs', action='store_true', help='Compare Tabs scenarios in both themes')
    parser.add_argument('--reference', default='retina')
    parser.add_argument('--native', default='release')
    parser.add_argument('--chrome-y', type=int, help='recorded Chrome viewport center, including toolbar')
    parser.add_argument('--output', type=Path, default=Path('dist'))
    args = parser.parse_args()
    args.offsets = []
    args.flows = []
    args.confirm_checks = []
    args.waves = []
    args.action_bounds = []
    args.action_input = []
    args.caption_offsets = []
    args.wave_states = []
    args.wave_color = []
    args.wave_letters = []
    args.wave_rules = []
    args.trajectories = []
    if args.chrome_y is None:
        args.chrome_y = 548 if args.accordion or args.actions or args.fields or args.tabs or args.slider else 547
    args.output.mkdir(parents=True, exist_ok=True)
    if args.tabs:
        W, H = 384, 256
    if args.slider:
        W, H = 448, 400
    if args.confirmation:
        W, H = 368, 276
    if args.accordion:
        W,H = 576,544
    family_name = 'Accordion' if args.accordion else 'Actions' if args.actions else 'Fields' if args.fields else 'Confirmation' if args.confirmation else 'Slider' if args.slider else 'Tabs' if args.tabs else 'Control'
    report = family_name + ' Motion.csv'
    with (args.output / report).open('w', newline='') as file:
        writer = csv.writer(file)
        content = args.accordion or args.actions or args.tabs or args.fields
        columns = ['demo','playback_seconds','reference_pts','native_pts','control_rgb_mae',
                   'content_rgb_mae' if content else 'label_rgb_mae']
        if args.tabs:
            for label in ('day', 'week', 'year'):
                columns.extend([f'reference_{label}_ink', f'native_{label}_ink'])
        writer.writerow(columns)
        demos = ['switch','checkbox'] if family_name == 'Control' else [family_name.lower()]
        if args.accordion:
            demos = ['accordion','accordion tiles']
        if args.actions:
            demos = ['action button','sweep','wave options']
            if (args.folder / f'{args.native}-action-button-pull.mp4').is_file():
                demos.append('action pull')
        if args.fields:
            demos = ['input','search']
            if (args.folder / f'{args.reference}-search-flow.mp4').is_file():
                demos.append('search flow')
        for name in demos:
            if name == 'accordion tiles':
                W,H = 576,480
            if args.fields:
                W,H = 544, 240 if name == 'input' else 480
            if args.actions:
                # Keep both recordings inside the shorter reset demo, away from the adjacent heading.
                W,H = {'action pull': (408, 180), 'action button': (504, 188), 'sweep': (504, 248), 'wave options': (560, 400)}[name]
            export(args, name, writer)

    if args.flows:
        with (args.output / 'Search Flow.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','renderer','first_active_sample_ms','editor_width','start_pts','end_pts',
                             'travel_px','speed_px_per_second','correlation'])
            writer.writerows(args.flows)

    if args.confirm_checks:
        with (args.output / 'Confirmation Alignment.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','region','time_s','content_dx','content_dy','correlation',
                             'reference_red_minus_blue','loom_red_minus_blue'])
            writer.writerows(args.confirm_checks)

    if args.offsets:
        with (args.output / 'Control Geometry.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo', 'region', 'native_dx_pt', 'native_dy_pt', 'best_fit_rgb_mae'])
            writer.writerows(args.offsets)

    if args.actions:
        with (args.output / 'Wave Timing.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','reference_peak_s','native_peak_s','delta_ms'])
            writer.writerows(args.waves)

    if args.caption_offsets:
        with (args.output / 'Action Captions.csv').open('w',newline='') as file:
            writer=csv.writer(file)
            writer.writerow(['demo','phase','engine','samples','median_leading_pt','median_center_y_pt',
                             'median_word_width_pt','max_leading_error_pt','max_vertical_error_pt'])
            writer.writerows(args.caption_offsets)
    if args.action_input:
        with (args.output / 'Action Input.csv').open('w',newline='') as file:
            writer=csv.writer(file)
            writer.writerow(['demo',*(f'{prefix}_{name}_ms' for prefix in ('react','loom')
                for name in ('down','up','pending','sample','commit_after_up','sample_after_commit'))])
            writer.writerows(args.action_input)
    if args.action_bounds:
        with (args.output / 'Action Bounds.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','phase','react_start_ms','loom_start_ms','start_delta_ms','span_ms',
                             'raw_mae_w_pt','raw_mae_h_pt','relative_mae_w_pt','relative_mae_h_pt',
                             'relative_p95_w_pt','relative_p95_h_pt','react_last_w_pt','loom_last_w_pt'])
            writer.writerows(args.action_bounds)

    if args.wave_rules:
        with (args.output / 'Sweep Underline.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','react_median_contrast','react_peak_contrast','react_rest_contrast','react_return_ms',
                             'loom_median_contrast','loom_peak_contrast','loom_rest_contrast','loom_return_ms'])
            writer.writerows(args.wave_rules)

    if args.wave_letters:
        with (args.output / 'Sweep Lettering.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','phase','region','time_s','react_pts','loom_pts','dx_pt','dy_pt',
                             'rgb_mae','best_fit_rgb_mae'])
            writer.writerows(args.wave_letters)

    if args.wave_color:
        with (args.output / 'Wave Color.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','react_r','react_g','react_b','loom_r','loom_g','loom_b','mae_r','mae_g','mae_b'])
            writer.writerows(args.wave_color)

    if args.wave_states:
        with (args.output / 'Wave Phases.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','react_success_ms','loom_success_ms','react_wave_start_ms','loom_wave_start_ms',
                             'react_duration_ms','loom_duration_ms','react_max_movie_gap_ms','loom_max_movie_gap_ms',
                             'react_max_state_gap_ms','loom_max_state_gap_ms'])
            writer.writerows(args.wave_states)

    if args.trajectories:
        with (args.output / 'Action Pull.csv').open('w', newline='') as file:
            writer = csv.writer(file)
            writer.writerow(['demo','time_ms','ref_dx','ref_dy','ref_width','ref_height',
                             'loom_dx','loom_dy','loom_width','loom_height'])
            writer.writerows(args.trajectories)
