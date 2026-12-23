#!/usr/bin/env python3
"""Detect doubled carousel captions and opacity accumulating on adjacent slides."""
import argparse
import csv
from pathlib import Path
import subprocess as sp
import numpy as np


def title_width(frame):
    # Horizontal captions are 13 pt Geist. The 150 pt central inset keeps
    # the optically stretched ends out of the measurement.
    band = frame[344:366,140:600].mean(axis=2)
    mask = np.max(abs(band-np.median(band)),axis=0)>42
    x = np.flatnonzero(mask)
    words = np.split(x,np.flatnonzero(np.diff(x)>10)+1)
    widths = [w[-1]-w[0]+1 for w in words if len(w)>4 and w[0]>0 and w[-1]+1<band.shape[1]]
    return max(widths,default=0)


def neighbor_samples(frame, vertical):
    if vertical:
        zones = [frame[6:17,184:264],frame[468:500,184:264]]
    else:
        zones = [frame[90:128,60:120],frame[90:128,620:680]]
    return np.array([z.mean(axis=(0,1)) for z in zones])


def measure(folder, vertical):
    # The export starts 350 ms into the recording and has 17.2 s per theme.
    direction = 'Vertical' if vertical else 'Horizontal'
    width, height = (448,512) if vertical else (740,480)
    file = folder / f'Carousel {direction} Comparison.mp4'
    cmd = ['ffmpeg','-v','error','-i',file,'-vf',f'crop={2*width}:{height}:0:44:exact=1',
           '-pix_fmt','rgb24','-f','rawvideo','-']
    reports = []
    with sp.Popen(cmd,stdout=sp.PIPE) as decoder:
        for theme in ('light','dark'):
            windows = [(3.4,3.95,[]), (12.5,14.7,[])]
            titles = []
            for i in range(round(17.2*60)):
                t = .35+i/60
                data = decoder.stdout.read(width*height*6)
                if len(data) != width*height*6:
                    raise ValueError(f'{file} stopped at {theme} frame {i}')
                pair = np.frombuffer(data,dtype=np.uint8).reshape(height,width*2,3)
                sides = pair[:,:width],pair[:,width:]
                for lo,hi,samples in windows:
                    if lo<=t<hi:
                        samples.append([neighbor_samples(frame,vertical) for frame in sides])
                if not vertical and 5.7<=t<6.5:
                    titles.append([title_width(frame) for frame in sides])

            for lo,hi,samples in windows:
                # Average equivalent patches in the flat areas of the two
                # inactive pictures, away from the glass controls and fruit.
                values = np.array(samples)
                for j,region in enumerate(('top','bottom') if vertical else ('left','right')):
                    a,b = values[:,:,j,:].transpose(1,0,2)
                    delta = float(abs(a-b).mean())
                    reports.append([direction,theme,lo,hi,region,len(samples),'rgb_mae',
                                    round(a.mean(),3),round(b.mean(),3),round(delta,3),8])
            if titles:
                if np.count_nonzero(np.array(titles)<50) > len(titles)*.1:
                    raise ValueError(f'Cannot locate moving captions in {file} {theme}')
                a,b = np.quantile(titles,.95,axis=0)
                reports.append([direction,theme,5.7,6.5,'title',len(titles),'p95_width_px',
                                round(a,3),round(b,3),round(abs(a-b),3),3])
        if decoder.stdout.read(1):
            raise ValueError(f'Unexpected trailing frames in {file}')
    if decoder.returncode:
        raise RuntimeError(f'Cannot decode {file}')
    return reports


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    args = parser.parse_args()
    rows = measure(args.folder,False)+measure(args.folder,True)
    with (args.folder/'Carousel Layers.csv').open('w',newline='') as fp:
        writer = csv.writer(fp)
        writer.writerow(['direction','theme','start_s','end_s','region','samples','metric',
                         'react_mean_or_width','loom_mean_or_width','error','limit'])
        writer.writerows(rows)
    failed = [r for r in rows if r[-2]>r[-1]]
    if failed:
        raise ValueError(f'{len(failed)} of {len(rows)} carousel layer checks failed. First: {failed[0]}')
    print('Passed',len(rows),'carousel layer checks')
