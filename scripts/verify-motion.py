#!/usr/bin/env python3
"""Record both appearances with one release build and compare to the React captures.

Run from the repo root on macOS. Pass the reference step to record React
before the native app, or reuse existing movies and geometry data. Both
sides keep their own capture clock. See Demo/README.md for the source build.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shlex
import shutil
import subprocess
import sys
import time

RELEASE = Path('.build/release')
DEMO = RELEASE / 'LoomGlassDemo'
MODULE_MAP = Path('.build/out/Intermediates.noindex/GeneratedModuleMaps/LoomAtomic.modulemap')
TOOLS = ['record-controls', 'record-carousel', 'record-popup', 'record-menu', 'record-rename',
         'inspect-demo-stages', 'inspect-loom-styles']
EXAMPLES = """
dialog-basic dialog-alert dialog-inline dialog-stack slide-to-confirm-compact slide-to-confirm-mirror
dropdown-menu-basic dropdown-menu-group dropdown-menu-stretch menu-basic menu-options menu-sides
button-props button-clear button-corners button-edge button-group-basic button-group-split
button-group-vertical button-link button-pull button-relay button-scrim button-scroll button-tinted
action-button-basic action-button-pull action-button-reset sweep-basic sweep-options sweep-pull
carousel-basic carousel-vertical badge-basic badge-colors badge-dock badge-inline badge-palette
badge-product badge-tint accordion-basic accordion-tiles card-basic card-widgets checkbox checkbox-colors
date-reel-basic input-basic range-slider range-slider-colors search-basic search-flow switch switch-colors
tabs-basic tabs-hold tabs-icons tabs-vertical toast-basic toast-custom toast-types toast-promise
""".split()
POPUPS = ['popover', 'select', 'popover-key', 'select-key']


def paired(names):
    return [name + suffix for name in names for suffix in ['', '-dark']]


def family(demo):
    if demo in paired(POPUPS):
        return 'popup'
    if demo.startswith(('menu-', 'dropdown-menu-')):
        return 'menu'
    if demo.startswith('carousel-'):
        return 'carousel'
    return 'controls'


def run(log, command, *, env=None):
    with log.open('w') as f:
        print(' '.join(map(str, command)), file=f, flush=True)
        process = subprocess.run(command, stdout=f, stderr=subprocess.STDOUT, env=env)
    if process.returncode:
        print('\n'.join(log.read_text(errors='replace').splitlines()[-12:]), file=sys.stderr)
        raise RuntimeError(f'{log.name} failed with exit code {process.returncode}. See {log}')


def build(logs):
    run(logs/'build.log', ['swift', 'build', '--configuration', 'release', '--product', DEMO.name])
    run(logs/'check.log', [DEMO, '--check'])
    run(logs/'record-window-build.log', ['swiftc', '-parse-as-library', '-target',
        f'{platform.machine()}-apple-macos15.0', 'scripts/record-window.swift', '-o', '.build/record-window'])
    # Reuse exactly the modules linked by the demo. Globbing every .o in the
    # release directory also picks up stale targets after a package migration.
    link_list = (MODULE_MAP.parent.parent / f'LoomGlass.build/Release/{DEMO.name}-p.build'
                 / 'Objects-normal' / platform.machine() / f'{DEMO.name}.LinkFileList')
    objects = [Path(p) for p in shlex.split(link_list.read_text()) if Path(p).name != 'main.o']
    if not {'LoomGlass.o', 'LoomGlassGallery.o'} <= {p.name for p in objects}:
        raise RuntimeError(f'Unexpected demo dependencies in {link_list}')
    for tool in TOOLS:
        run(logs/f'{tool}-build.log', ['swiftc', '-I', RELEASE, '-Xcc', f'-fmodule-map-file={MODULE_MAP}',
                                       f'scripts/{tool}.swift', *objects, '-o', RELEASE/tool])


def fingerprint():
    # A changed executable, recorder, shader or fixture invalidates a partial batch.
    digest = hashlib.sha256()
    files = [DEMO, Path('.build/record-window'), *(RELEASE/t for t in TOOLS)]
    files += sorted(Path('scripts').glob('*.json'))
    for target in ('LoomGlass_LoomGlass', 'LoomGlass_LoomGlassGallery', 'Loom_LoomUI', 'Loom_LoomCompiler'):
        bundle = RELEASE / (target + '.bundle')
        files += sorted(f for f in bundle.rglob('*') if f.is_file())
    for file in files:
        digest.update(str(file).encode())
        digest.update(file.read_bytes())
    return digest.hexdigest()


def scene_duration(name):
    """Capture plan in seconds, shared between the Chrome and Swift drivers."""
    scene = name.removesuffix('-dark')
    if scene in POPUPS:
        return 3.5 if scene.endswith('-key') else 5.6
    if scene.startswith(('menu-', 'dropdown-menu-')):
        return 4.6 if scene == 'menu-options' else 3.6
    if scene.startswith('carousel-'):
        plan = json.loads(Path('scripts/carousel-gestures.json').read_text())
        return plan['end'] / 1000 + 0.3
    if scene.startswith('button-group-'):
        return {'split': 7.3, 'vertical': 8.4, 'basic': 10.9}[scene.split('-')[-1]]
    if scene.startswith('button-'):
        return 4.6
    if scene.startswith('dialog-'):
        return 4.8
    if scene.startswith('toast-'):
        return 9.8 if scene == 'toast-promise' else 3.9
    if scene.startswith(('badge-', 'card-')):
        if scene == 'card-widgets':
            return 1.8
        return 7.4 if scene.endswith('-basic') else 3.8
    if scene.startswith('tabs-'):
        return 7
    if scene.startswith(('action-button-', 'sweep-', 'accordion-', 'input-', 'search-', 'slide-to-confirm-')):
        return 8.5
    return {'date-reel-basic': 15.9, 'switch': 6, 'switch-colors': 4.5,
            'range-slider': 6.2, 'range-slider-colors': 4.5,
            'checkbox': 4.5, 'checkbox-colors': 4.5}[scene]


def video_ok(file, name, size=(1440,920)):
    if not file.is_file():
        return False
    result = subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'stream=width,height,duration',
                             '-of', 'json', file], capture_output=True, text=True)
    if result.returncode:
        return False
    streams = json.loads(result.stdout).get('streams', [])
    # A stopped ScreenCaptureKit session can return success and leave a
    # decodable but truncated movie. Preserve the last interaction on resume.
    threshold = scene_duration(name) - 0.25
    # The compositor stops emitting frames once an unobscured native window
    # becomes static. The driver still checks the final state up to stopCapture.
    # Accept a silent tail only after the last scheduled gesture has settled.
    if size == (1440, 920):
        scene = name.removesuffix('-dark')
        if scene.startswith('dialog-'):
            # Compare-dialogs also checks the last decoded timestamps and
            # rejects a changing frame at the end of a short recording.
            threshold = 3.760 + .150
        elif family(scene) == 'menu':
            threshold = 3.7 if scene == 'menu-options' else 2.55
        elif scene.startswith('toast-') and scene != 'toast-promise':
            threshold = 3.1
        elif scene.startswith('tabs-'):
            threshold = 6.3
        else:
            threshold = {'checkbox': 3.5, 'switch': 5.4, 'popover': 5, 'select': 5}.get(scene, threshold)
    for stream in streams:
        try:
            duration = float(stream.get('duration', 0))
        except (ValueError, TypeError):
            continue
        if (stream.get('width'), stream.get('height')) == size and duration >= threshold:
            return True
    return False


def record_reference(options, logs, demos):
    """Build and exercise the upstream TSX entry points on the capture clock."""
    root, css = options.reference_root, options.site_css
    if not root or not (root/'src/docs/demos').is_dir() or not css or not css.is_file():
        raise ValueError('Set REFERENCE_ROOT to the source tree and SITE_CSS to the compiled stylesheet')
    if not Path('.build/record-window').is_file():
        raise ValueError('Run the build step first to compile the window recorder')
    raw = options.raw
    raw.mkdir(parents=True, exist_ok=True)
    options.popups.mkdir(parents=True, exist_ok=True)
    cmd = ['node', 'scripts/record-controls-reference.cjs', root, css]
    digest = hashlib.sha256()
    files = [css, *sorted(Path('Sources/LoomGlass/Resources/Fonts').glob('*.ttf'))]
    files += sorted(Path('scripts').glob('inspect-*.cjs'))
    files += sorted((root/'src').rglob('*.tsx')) + sorted((root/'src').rglob('*.ts'))
    files += sorted(Path('scripts').glob('record-*-reference.cjs')) + sorted(Path('scripts').glob('*.json'))
    for path in files:
        digest.update(path.name.encode())
        digest.update(path.read_bytes())
    signature = digest.hexdigest()
    stamp = raw/'reference.sha256'
    if stamp.exists() and stamp.read_text().strip() != signature:
        raise RuntimeError(f'Reference sources or gestures changed in {raw}. Choose a new raw folder.')
    stamp.write_text(signature + '\n')
    progress = raw/'recorded-scenes.txt'
    passed = set(progress.read_text().split()) if progress.exists() else set()
    grouped = {}
    for name in demos:
        folder = options.popups if family(name) == 'popup' else raw
        file = folder/f'retina-{name}.mp4'
        if name in passed and video_ok(file, name, size=(1442,1000)):
            continue
        if file.exists():
            raise FileExistsError(f'Inspect incomplete or untracked reference {file} before resuming')
        grouped.setdefault(folder, []).append(name)
    env = dict(os.environ, LOOM_REFERENCE_PROGRESS=str(progress.resolve()))
    for folder, names in grouped.items():
        print('Recording',len(names),'React examples in',folder,flush=True)
        # On macOS Chrome can stop exposing a page as an independent window
        # after repeatedly opening and closing contexts. Restart the browser
        # only when recording has not started. Never overwrite any movie.
        remaining = names
        retried = set()
        while remaining:
            first = remaining[0]
            log = logs/f'reference-{first}{"-retry" if first in retried else ""}.log'
            try:
                run(log, [*cmd, folder, *remaining], env=env)
                break
            except RuntimeError:
                if 'Expected one visible window, found 0' not in log.read_text(errors='replace'):
                    raise
                saved = set(progress.read_text().split()) if progress.exists() else set()
                remaining = [name for name in remaining if name not in saved]
                if not remaining or remaining[0] in retried or (folder/f'retina-{remaining[0]}.mp4').exists():
                    raise
                retried.add(remaining[0])
                print('Restarting Chrome at', remaining[0], flush=True)
    for name in demos:
        folder = options.popups if family(name) == 'popup' else raw
        file = folder/f'retina-{name}.mp4'
        if not video_ok(file, name, size=(1442,1000)):
            raise ValueError(f'Expected a 1442 x 1000 Chrome window at {file}. Check the viewport before comparing.')
    for option in ('--styles', '--preview-layout'):
        print('React',option,flush=True)
        run(logs/f'reference{option}.log', [*cmd, raw, option])


def capture(options, logs, requests):
    stamp = logs/'build.sha256'
    actual = fingerprint()
    if stamp.exists() and stamp.read_text().strip() != actual:
        raise ValueError('The release build changed. Use a new prefix to keep the old captures.')
    stamp.write_text(actual + '\n')
    for i, (prefix, name) in enumerate(requests, 1):
        kind = family(name)
        folder = options.popups if kind == 'popup' else options.raw
        base = f'{prefix}-{name}'
        movie, done = folder/(base+'.mp4'), logs/(base+'.done')
        if done.exists() and video_ok(movie, name):
            continue
        if movie.exists():
            raise FileExistsError(f'Found a recording with no successful check. Review {movie} before resuming.')
        print(f'{i:3}/{len(requests)} {base}', flush=True)
        for attempt in range(2):
            log = logs/f'{base}-{attempt + 1}.log'
            try:
                run(log, [RELEASE/('record-'+kind), name, folder, prefix])
                break
            except RuntimeError:
                # The new window can miss its first ScreenCaptureKit enumeration.
                if attempt or movie.exists() or 'found 0' not in log.read_text(errors='replace').lower():
                    raise
                time.sleep(0.3)
        if not video_ok(movie, name):
            raise RuntimeError(f'Cannot read {movie} as a 1440 x 920 window recording')
        done.write_text(actual + '\n')
    if fingerprint() != actual:
        raise RuntimeError('The release build changed while recording. Repeat with a fresh prefix.')


def compare(options, logs):
    raw, prefix, out = options.raw, options.prefix, options.output
    def compare_one(name, *args, suffix=''):
        print('Comparing', name+suffix, flush=True)
        run(logs/(name+suffix+'.log'), [sys.executable, f'scripts/{name}.py', *args])

    for name in ['buttons', 'groups', 'dialogs', 'surfaces', 'reels']:
        compare_one('compare-'+name, raw, prefix, out)
    compare_one('measure-button-motion', raw, prefix, out)
    for flag in ['', 'slider', 'confirmation', 'actions', 'fields', 'accordion', 'tabs']:
        compare_one('compare-controls', raw, '--native', prefix, '--output', out,
                    *(['--'+flag] if flag else []), suffix='-'+(flag or 'switch'))
    compare_one('compare-menus', raw, '--paired', '--native', prefix, '--output', out)
    compare_one('compare-carousel', raw, out, '--prefix', prefix)
    compare_one('check-carousel-layers', out)
    compare_one('compare-toast-swipes', raw, '--prefix', prefix, '--dest', out)
    compare_one('compare-toast-swipes', raw, '--prefix', prefix, '--dest', out, '--promise', suffix='-promise')
    compare_one('compare-popups', options.popups, '--reference', 'retina', '--native', prefix,
                '--include-dark', '--output', out)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('raw', type=Path, help='React and Loom recording folder')
    p.add_argument('prefix', help='New, unique recording prefix')
    p.add_argument('output', type=Path, help='Destination for inspection movies and reports')
    p.add_argument('--popups', type=Path, help='Optional separate popup capture folder')
    p.add_argument('--reference-root', type=Path, default=os.environ.get('REFERENCE_ROOT'))
    p.add_argument('--site-css', type=Path, default=os.environ.get('SITE_CSS'))
    p.add_argument('--steps', nargs='+', choices=['build','reference','capture','trials','compare','layout'],
                   default=['build','capture','trials','compare','layout'])
    opt = p.parse_args()
    if 'reference' in opt.steps:
        if not opt.reference_root:
            p.error('Set REFERENCE_ROOT or pass --reference-root')
        if subprocess.run(['node', 'scripts/check-upstream.cjs', opt.reference_root]).returncode:
            p.exit(1)
    if not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_-]*', opt.prefix) or opt.prefix == 'retina':
        p.error('Choose a simple prefix other than the React prefix retina')
    opt.popups = opt.popups or opt.raw
    opt.output.mkdir(parents=True, exist_ok=True)
    logs = opt.output.parent/(opt.output.name+'-logs-'+opt.prefix)
    logs.mkdir(parents=True, exist_ok=True)
    demos = paired(EXAMPLES+POPUPS)
    if 'build' in opt.steps:
        build(logs)
    elif {'capture', 'trials'} & set(opt.steps):
        # The standalone host exports its theme vocabulary on first launch.
        # A separate SwiftPM packaging run can refresh the bundle between
        # build and capture. Materialize that export before fingerprinting.
        run(logs/'preflight.log', [DEMO, '--check'])
    if 'reference' in opt.steps:
        record_reference(opt, logs, demos)
    if 'capture' in opt.steps or 'compare' in opt.steps:
        for demo in demos:
            folder = opt.popups if family(demo) == 'popup' else opt.raw
            if not video_ok(folder/f'retina-{demo}.mp4', demo, (1442,1000)):
                p.error(f'Incomplete or missing React recording for {demo} in {folder}')
            if 'compare' in opt.steps and 'capture' not in opt.steps:
                if not video_ok(folder/f'{opt.prefix}-{demo}.mp4', demo):
                    p.error(f'Incomplete or missing Loom recording for {demo} in {folder}')
    if 'layout' in opt.steps:
        for name in ('react-previews.json', 'react-styles.json'):
            source, target = opt.raw/name, opt.output/name
            if source.is_file() and source.resolve() != target.resolve():
                shutil.copyfile(source, target)
            if not target.is_file():
                p.error(f'Missing {name}. Run the React geometry probes into {opt.raw} before layout.')
    if 'capture' in opt.steps:
        capture(opt, logs, [(opt.prefix, demo) for demo in demos])
    issues = []
    if 'trials' in opt.steps:
        trials = [(f'{opt.prefix}-trial{i}', 'action-button-basic') for i in range(1,15)]
        capture(opt, logs, trials)
        try:
            run(logs/'trials.log', [sys.executable, 'scripts/measure-deployment-runs.py',
                *(opt.raw/f'{tag}-{demo}-wave.json' for tag, demo in trials),
                '--output', opt.output/'Deployment Runs.csv'])
        except RuntimeError as error:
            issues.append(str(error))
    if 'compare' in opt.steps:
        compare(opt, logs)
    if 'layout' in opt.steps:
        for tool in TOOLS[-2:]:
            run(logs/f'{tool}.log', [RELEASE/tool, opt.output])
    if issues:
        raise RuntimeError('\n'.join(issues))
    print('Completed', ', '.join(opt.steps), 'at', opt.output)


if __name__ == '__main__':
    main()
