"""Check GlassDialog layout and press/release, then pair recordings on the capture clock."""
import argparse
import csv
import json
from pathlib import Path
import runpy
import subprocess

import numpy as np

helpers = runpy.run_path(str(Path(__file__).with_name("compare-groups.py")))
read, header = helpers["read"], helpers["header"]
W, H = 576, 416
read.__globals__.update(W=W,H=H)
modes = {"basic":"Rename", "alert":"Trash", "stack":"Draft", "inline":"Album"}
times = np.arange(264)/60


def check(data, name, shift, output):
    ref, native = data
    if not native["success"]:
        raise ValueError(name + " wrong answer or dialog still open")
    for k in ("x","y","width","height"):
        if abs(ref["pane"][k]+(shift if k=="x" else 0)-native["pane"][k])>.05:
            raise ValueError(f"{name}: wrong pane {k}")
    for phase in ("rest", "mid", "pressed", "returned", "final"):
        for i,(a,b) in enumerate(zip(ref[phase],native[phase],strict=True)):
            expected, measured = a["width"]/ref["rest"][i]["width"],b["width"]/native["rest"][i]["width"]
            if max(abs(b["x"]-shift-a["x"]),abs(b["y"]-a["y"])) > .05:
                raise ValueError(f"{name} {phase}: action moved off center")
            if phase == "mid" and i==0:
                if not .9701 < measured < .9999:
                    raise ValueError(f"{name}: missing 150 ms press transition")
            else:
                if max(abs(a[k]+(shift if k=="x" else 0)-b[k]) for k in ("x","y","width","height"))>.05:
                    raise ValueError(f"{name} {phase} {i}: unexpected geometry {a} vs {b}")
            output.writerow([name, phase, a["title"], round(expected,5), round(measured,5),
                             round(b["x"]-shift-a["x"],4),round(b["y"]-a["y"],4)])


def compare(folder,tag,out,variant,dark,geometry,timing,strict):
    name="dialog-"+variant+("-dark" if dark else "")
    base=[folder/f"{p}-{name}" for p in ("retina",tag)]
    data=[json.loads(Path(str(p)+"-pane.json").read_text()) for p in base]
    shift=16 if variant=="inline" else 0
    if strict:
        check(data,name,shift,geometry)
    stamps, videos = zip(*(read(p.with_suffix(".mp4"),center) for p,center in zip(base,[(720,547),(720+shift,460)])))
    # ScreenCaptureKit may stop producing frames as soon as the window
    # becomes static. Release is at 3.760 s and the exit takes 150 ms.
    for stamp,frames in zip(stamps,videos):
        if stamp[-1] < 3.760 + .150:
            raise ValueError(name+" recording ended before the exit animation finished")
        if stamp[-1] < times[-1]:
            last_change = np.abs(frames[-1].astype(np.int16)-frames[-2]).mean()
            if last_change > 1.0:
                raise ValueError(name+" recording ended in motion")
    # Only the action area is measured. Page-wide dialogs cover different
    # backgrounds, including the app's sidebar outside the demo.
    mask = np.zeros((H,W),dtype=bool)
    for item in data[0]["rest"]:
        x,y=round(item["x"])-720+W//2,round(item["y"])-460+H//2
        half=int(item["width"]/2)
        mask[y-26:y+26,x-half-2:x+half+2]=True
    title="Dialog · "+modes[variant]+(" · Dark" if dark else " · Light")
    frame=np.empty((44+H,W*2,3),np.uint8)
    frame[:44]=header(W,title)
    # Both themes use the same time base and geometry.
    indices=[np.maximum(0,np.searchsorted(stamp,times,side="right")-1) for stamp in stamps]
    errors=[]
    for t,i,j in zip(times,*indices):
        a,b=videos[0][i],videos[1][j]
        diff=np.abs(a[mask].astype(np.int16)-b[mask]).mean()
        timing.writerow([name,round(t,6),stamps[0][i],stamps[1][j],round(diff,3)])
        if 1.35<=t<3.76:
            errors.append(diff)
        frame[44:,:W],frame[44:,W:]=a,b
        yield frame.tobytes()
    print(name,"action RGB MAE", round(np.mean(errors),2))


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("tag")
    parser.add_argument("out",type=Path)
    parser.add_argument("--baseline",action="store_true",help="Measure the original light-mode recordings without enforcing the new geometry")
    args=parser.parse_args()
    args.out.mkdir(parents=True,exist_ok=True)
    with (args.out/"Dialog Geometry.csv").open("w",newline="") as gf,(args.out/"Dialog Motion.csv").open("w",newline="") as mf:
        geo,motion=csv.writer(gf),csv.writer(mf)
        geo.writerow(["demo","phase","label","reference_scale","loom_scale","center_dx","center_dy"])
        motion.writerow(["demo","playback_seconds","reference_pts","native_pts","actions_rgb_mae"])
        for scene,title in modes.items():
            cmd=["ffmpeg","-v","error","-y","-f","rawvideo","-pix_fmt","rgb24","-s",f"{2*W}x{H+44}",
                 "-r","60","-i","-","-c:v","libx264","-crf","14","-preset","veryfast","-pix_fmt","yuv420p",
                 "-movflags","+faststart",args.out/f"Dialog {title} Comparison.mp4"]
            with subprocess.Popen(cmd,stdin=subprocess.PIPE) as process:
                for dark in ([False] if args.baseline else [False,True]):
                    for frame in compare(args.folder,args.tag,args.out,scene,dark,geo,motion,not args.baseline):
                        process.stdin.write(frame)
                process.stdin.close()
            if process.returncode:
                raise RuntimeError("Video encoding failed")
