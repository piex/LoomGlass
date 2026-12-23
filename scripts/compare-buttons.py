"""Compare all Button demos at the same capture times, without aligning individual controls."""
import argparse
import csv
import json
import math
from pathlib import Path
import runpy
import subprocess

import numpy as np

helpers = runpy.run_path(str(Path(__file__).with_name('compare-groups.py')))
read, header, content_offset = helpers['read'], helpers['header'], helpers['content_offset']
scenes = {'clear': ('Button', 576, 288), 'props': ('Button Props', 576, 456),
          'tinted': ('Button Tinted', 500, 218), 'link': ('Button Link', 500, 230),
          'scrim': ('Button Scrim', 644, 384), 'corners': ('Button Corners', 644, 288),
          'pull': ('Button Pull', 576, 288)}


# The review player and the correlation report must use exactly the same
# sample times. Adding a fractional offset to i/60 could skip a source frame.
comparison_times = np.arange(3, 261) / 60


def covers_window(path, pts, end):
    if pts[-1] >= end:
        return True
    # A static ScreenCaptureKit window can end with a long final sample.
    # Honor its encoded presentation interval without extrapolating beyond it.
    info = json.loads(subprocess.check_output([
        'ffprobe','-v','error','-select_streams','v:0','-show_entries',
        'frame=best_effort_timestamp_time,duration_time','-of','json',path]))
    last = info['frames'][-1]
    return float(last['best_effort_timestamp_time']) + float(last.get('duration_time',0)) > end


def label_center(frame, box, x_shift, dark_ink):
    # Compare the visible ink inside the lens, excluding the rim and shadow.
    cx = round(box["x"] - x_shift) - 720 + frame.shape[1]//2
    cy = round(box["y"]) - 460 + frame.shape[0]//2
    half = int(box["width"]/2)-11
    roi = frame[cy-12:cy+12,cx-half:cx+half]
    mask = roi.max(2)<115 if dark_ink else roi.min(2)>174
    yy,xx = np.where(mask)
    if len(yy)<8:
        raise ValueError('Missing label near '+str((cx,cy)))
    return ((xx.max()+xx.min()+1)/2-half, (yy.max()+yy.min()+1)/2-12)


def check_tint_row(name, web_frame, app_frame, boxes, tint_rows):
    # Only the first sample is completely transparent. The rim should mirror
    # the stage outside the orange disk, with the opposite contrast at night.
    for i, box in enumerate(boxes[4:9]):
        x = round(box['x']) - 720 + web_frame.shape[1]//2
        y = round(box['y']) - 460 + web_frame.shape[0]//2
        def lens(frame):
            return frame[y-24:y+24, x-40:x+40].astype(float)
        def reflection(crop):
            return crop[1:5, 35:45, 1].mean() - crop[10:14, 35:45, 1].mean()
        web, app = lens(web_frame), lens(app_frame)
        contrast, measured = reflection(web), reflection(app)
        if i == 0 and (abs(contrast) < 10 or measured / contrast < 0.5):
            raise ValueError(f'{name} missing reflection over orange backdrop: {contrast} vs {measured}')
        tint_rows.append([name,box['text'],round(np.abs(web-app).mean(),3),
                          round(contrast,3),round(measured,3)])


def check_scroll(folder, prefix, out):
    """Use viewport coordinates to compare motion against the moving ruler."""
    rows = []
    for name in ['button-scroll', 'button-scroll-dark']:
        ref, app = [json.loads((folder/f'{tag}-{name}-scroll.json').read_text())
                    for tag in ['retina', prefix]]
        if len(ref) != 4:
            raise ValueError(f'{name}: incomplete scroll samples')
        for a,b in zip(ref, app, strict=True):
            if any(a[k] != b[k] for k in ('ms','index','offset')):
                raise ValueError(f'{name}: scroll gesture mismatch')
            if max(abs(a[k]-b[k]) for k in ('pull','height')) > .15:
                raise ValueError(f'{name}: unexpected response at {a["ms"]} ms: {a} vs {b}')
            rows.append([name, a['ms'], a['index'], a['offset'],
                         *[round(sample[k], 4) for k in ('pull','height') for sample in (a,b)]])
    with (out/'Button Scroll.csv').open('w',newline='') as fp:
        writer = csv.writer(fp)
        writer.writerow(['demo','time_ms','button_index','scroll_pt','reference_pull_pt','native_pull_pt',
                         'reference_height_pt','native_height_pt'])
        writer.writerows(rows)


def check_edge(folder, prefix, out):
    """Preserve the sampling clocks, including deliberate grabs during a return."""
    gestures = json.loads(Path(__file__).with_name("button-gestures.json").read_text())["edge"]
    with (out/'Button Edge.csv').open('w', newline='') as stream:
        writer = csv.writer(stream)
        writer.writerow(['demo','time_ms','index','react_ms','loom_ms','react_dx','loom_dx','react_dy','loom_dy',
                         'react_width','loom_width','react_height','loom_height','center_error_pt'])
        for name in ('button-edge','button-edge-dark'):
            sources = []
            for tag in ('retina',prefix):
                trace = json.loads((folder/f'{tag}-{name}-bounds.json').read_text())
                for spec,event in zip(gestures,trace['events'],strict=True):
                    action = 'move' if spec[1]=='out' else spec[1]
                    if abs(spec[0]-event[0])>40 or event[1] not in ('pointer'+action,'pointer'+spec[1]):
                        raise ValueError(f'{name}: input timing mismatch {spec} {event}')
                frames=trace['frames']
                if len(frames)<150 or frames[0][0]>40 or frames[-1][0]<4250:
                    raise ValueError(f'{name}: incomplete host trace')
                sources.append(frames)
            # Same playback samples as the movie, measured from the recorder's READY.
            for tick in range(258):
                ms = 60+tick*1000/60
                index = 1 if ms<3250 else 0
                boxes=[]
                for frames in sources:
                    f = min(frames,key=lambda f:abs(f[0]-ms))
                    if abs(f[0]-ms)>40:
                        raise ValueError(f'{name}: missing sample at {ms}')
                    x,y,w,h=f[1+index]
                    start=frames[0][1+index]
                    boxes.append([f[0],x-start[0],y-start[1],w,h])
                a,b=boxes
                error=math.hypot(a[1]-b[1],a[2]-b[2])
                if tick in (70,90,110,144,178,228) and error>.16:
                    raise ValueError(f'{name}: held displacement at {ms} ms differs by {error}')
                writer.writerow([name,round(ms,2),index,*[round(v,4) for pair in zip(a,b) for v in pair],round(error,4)])


def check_relay(folder, prefix, out):
    """Compare the previous host during the next press, in page coordinates."""
    rows = []
    for name in ('button-relay','button-relay-dark'):
        ref, app = [json.loads((folder/f'{tag}-{name}-relay.json').read_text())
                    for tag in ('retina',prefix)]
        if len(ref) != 9:
            raise ValueError(f'{name}: missing handoff samples')
        for i,(a,b) in enumerate(zip(ref,app,strict=True)):
            if any(a[k] != b[k] for k in ('ms','index','offset')):
                raise ValueError(f'{name}: handoff gesture mismatch')
            distance = math.hypot(a['x']-b['x'],a['pull']-b['pull'])
            # At peak velocity one 60 Hz refresh covers ~1.5 pt. At rest
            # the two hosts should agree to a fraction of a point.
            limit = .15 if i%3 == 0 else 1.6
            if max(distance, abs(a['height']-b['height'])) > limit:
                raise ValueError(f'{name}: discontinuity at {a["ms"]} ms: {a} vs {b}')
            rows.append([name,a['ms'],a['index'],('held','release+70ms','release+140ms')[i%3],
                         *[round(row[k],4) for k in ('x','pull','height') for row in (a,b)],round(distance,4)])
    with (out/'Button Relay.csv').open('w',newline='') as fp:
        writer = csv.writer(fp)
        writer.writerow(['demo','time_ms','button_index','phase','reference_x','loom_x','reference_y',
                         'loom_y','reference_height','loom_height','center_error_pt'])
        writer.writerows(rows)


def export(folder, prefix, out, scene, report, tint_rows, inline_rows):
    title,w,h = scenes[scene]
    read.__globals__.update(W=w,H=h)
    cmd = ['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24',
           '-s',f'{2*w}x{h+44}','-r','60','-i','-','-c:v','libx264',
           '-crf','14','-preset','veryfast','-pix_fmt','yuv420p','-movflags','+faststart',
           str(out / (title+' Comparison.mp4'))]
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as process:
        for suffix in ['', '-dark']:
            name = 'button-'+scene+suffix
            paths = [folder / f'{tag}-{name}' for tag in ['retina',prefix]]
            web,native = [json.loads(path.with_suffix('.json').read_text()) for path in paths]
            for i,(a,b) in enumerate(zip(web,native,strict=True)):
                errors = [b[key]-a[key]-(16 if key=='x' else 0) for key in ['x','y','width','height']]
                report.append([name,i,a.get('text','')]+[round(v,3) for v in errors])
                if max(map(abs, errors)) > 1:
                    raise ValueError(f'{name} {i}: viewport-relative geometry mismatch {errors}')
            # Center the same fixed crop on the full 64 pt scroll range.
            rise = 32 if scene == 'scroll' else 0
            ta, a = read(paths[0].with_suffix('.mp4'),(720,547-rise))
            tb, b = read(paths[1].with_suffix('.mp4'),(736,460-rise))
            # Stable high-contrast controls. The tint ramp and photo stage do
            # not have enough contrast to infer ink reliably from luminance.
            web_frame = a[max(0, np.searchsorted(ta,.20,side='right')-1)]
            app_frame = b[max(0, np.searchsorted(tb,.20,side='right')-1)]
            if scene == 'props':
                check_tint_row(name, web_frame, app_frame, web, tint_rows)
            if scene == 'corners':
                # The ruled backdrop was lost when the two effects were nested.
                for frame in [web_frame,app_frame]:
                    lines = frame[24:-24,55:115].mean((1,2))
                    if np.ptp(lines)<8:
                        raise ValueError(f'{name}: missing ruled backdrop')
            checks = {'clear':[0], 'props':[1,2,9,10,11,12,14,16],
                      'tinted':[0,1,2,4,5,6,7], 'link':[0], 'corners':[1]}
            for i in checks.get(scene,[]):
                dark_ink = (scene=='clear' and not suffix) or (suffix and
                    (scene=='corners' or (scene=='tinted' and i==1) or (scene=='props' and i==16)))
                ref = label_center(web_frame, web[i], 0, dark_ink)
                result = label_center(app_frame, native[i], 16, dark_ink)
                delta = [v-u for u,v in zip(ref,result)]
                report[i-len(web)].extend(delta)
                if abs(delta[0])>1.5 or abs(delta[1])>1:
                    raise ValueError(f'{name} {i}: label moved {delta}')
            for i, box in enumerate(web):
                dx, dy, confidence = content_offset(web_frame, app_frame, dict(box,y=box["y"]+rise))
                if confidence < .85 or dx != 0 or dy != 0:
                    raise ValueError(f'{name} {i}: check label or icon at 200 ms, {(dx,dy,confidence)}')
                row = report[i-len(web)]
                row += ['']*(9-len(row)) + [dx,dy,confidence]
            # Text and SVG at both ends of the flex row have independent
            # alignment. The plus-only button is already covered above.
            icons = {'clear': [(0,-1)], 'props': [(13,-1),(14,1)], 'link': [(0,1)],
                     'scrim': [(0,1),(1,-1)], 'corners': [(0,-1)]}
            for i, side in icons.get(scene, []):
                box = web[i]
                for part, offset in helpers['inline_offsets'](web_frame,app_frame,box,side,box['height']/2):
                    inline_rows.append([name,i,box['text'],part,200,*offset])
                    if offset[:2] != (0,0) or offset[2] < .8:
                        raise ValueError(f"{name} {box['text']} {part} at rest: {offset}")
            times = comparison_times
            if not all(covers_window(path.with_suffix('.mp4'), pts, times[-1])
                       for path,pts in zip(paths,[ta,tb])):
                raise ValueError('Truncated capture '+name)
            left,right = (np.maximum(0,np.searchsorted(t,times,side='right')-1) for t in (ta,tb))
            frame = np.empty((h+44,w*2,3),np.uint8)
            frame[:44] = header(w,title+('  /  Dark' if suffix else '  /  Light'))
            for i,j in zip(left,right):
                frame[44:,:w],frame[44:,w:] = a[i],b[j]
                process.stdin.write(frame.tobytes())
            del a,b
    if process.returncode:
        raise RuntimeError('Video encoder failed')


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('folder',type=Path)
    parser.add_argument('prefix')
    parser.add_argument('out',type=Path)
    parser.add_argument('scenes',nargs='*')
    args=parser.parse_args()
    args.out.mkdir(exist_ok=True,parents=True)
    report=[['demo','index','label','center_dx','center_dy','width_delta','height_delta','ink_dx','ink_dy','content_dx','content_dy','correlation']]
    tint_rows, inline_rows = [], []
    if 'scroll' in args.scenes or (not args.scenes and (args.folder / f'{args.prefix}-button-scroll.mp4').is_file()):
        scenes['scroll'] = ('Button Scroll', 576, 216)
        check_scroll(args.folder,args.prefix,args.out)
    if 'relay' in args.scenes or (not args.scenes and (args.folder / f'{args.prefix}-button-relay.mp4').is_file()):
        scenes['relay'] = ('Button Relay', 576, 288)
        check_relay(args.folder,args.prefix,args.out)
    if 'edge' in args.scenes or (not args.scenes and (args.folder / f'{args.prefix}-button-edge.mp4').is_file()):
        scenes['edge'] = ('Button Edge', 576, 288)
        check_edge(args.folder,args.prefix,args.out)
    for scene in args.scenes or scenes:
        export(args.folder,args.prefix,args.out,scene,report,tint_rows,inline_rows)
    if inline_rows:
        with (args.out/'Button Icons.csv').open('w',newline='') as fp:
            writer = csv.writer(fp)
            writer.writerow(['demo','index','label','part','time_ms','content_dx','content_dy','correlation'])
            writer.writerows(inline_rows)
    if tint_rows:
        with (args.out/'Button Tint.csv').open('w',newline='') as fp:
            writer=csv.writer(fp)
            writer.writerow(['demo','tint','rgb_mae','reference_green_edge_contrast','native_green_edge_contrast'])
            writer.writerows(tint_rows)
    with (args.out/'Button Geometry.csv').open('w',newline='') as fp:
        csv.writer(fp).writerows(report)
    print(len(report)-1,'button bounds checked')
