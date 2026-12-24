# LoomGlass demo and motion comparisons

For the public component API, installation and business example, see the [LoomGlass guide](../README.md). Run all commands below from the **package root**. The repository and source ZIP omit app binaries, recordings and historical measurements.

Open **LoomGlass Examples** in the menu bar for 22 independent component windows. The Code tab and Copy action use the same [standalone Loom screens](Gallery/Resources/Examples/). The original **Components** menu keeps the gallery, including its demo-specific state, animation sequences and comparison layouts. The measurements below describe those gallery scenes.

This native macOS app follows the layout and examples of the [Liquid Glass UI website](https://liquidglass.onemorethink.dev/) and its [docs](https://liquidglass.onemorethink.dev/docs). The 22 controls follow the [pinned upstream source](../UPSTREAM_COMMIT). [Telegram Loom](https://github.com/TelegramMessenger/Loom) handles the interface, AppKit provides windows and text input, and Metal renders the glass. The app runs locally without Chrome or a web view.

The glass effects draw on Bilal Gürsen’s Liquid Glass UI design and shaders, Chetan Padia’s Glisse bezel dispersion and Jakub Antalik’s Distortion Waves.

Original LoomGlass work is licensed under [MITNC-1.0](../LICENSE). The reference is [Liquid Glass UI v3.4.28](https://github.com/bilalgursen/liquid-glass/tree/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass). See the [upstream MIT notice](../Sources/LoomGlass/Resources/Liquid-Glass-UI-LICENSE.txt), [Hugeicons license](../Sources/LoomGlass/Resources/Hugeicons-LICENSE.txt), [Geist and Geist Mono license](../Sources/LoomGlass/Resources/Fonts/Geist-LICENSE.txt), [Cal Sans license](../Sources/LoomGlass/Resources/Fonts/CalSans-LICENSE.txt) and [Loom license](../Vendor/Loom/LICENSE).

## Changes in the 3.4.28 baseline

The [comparison with 3.4.17](https://github.com/bilalgursen/liquid-glass/compare/329e7e77f36dfe5993fc92a1101bfb4672bc18ce...3b8629b422298e55943fdde44501746527aba93b) covers the [3.4.18–3.4.28 releases](https://github.com/bilalgursen/liquid-glass/blob/3b8629b422298e55943fdde44501746527aba93b/src/docs/content.ts#L3495-L3667). LoomGlass v0.0.2 includes this update and keeps all 22 public Loom component signatures unchanged.

| Area | What LoomGlass does |
| --- | --- |
| [Switch](https://github.com/bilalgursen/liquid-glass/blob/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass/controls/Switch.tsx) and [Slide to Confirm](https://github.com/bilalgursen/liquid-glass/blob/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass/glass-slide-to-confirm.tsx) | Disabling a captured drag discards the drag and its fallback tap, even if the host re-enables the control before release. A fresh press works immediately. |
| [Slider](https://github.com/bilalgursen/liquid-glass/blob/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass/controls/RangeSlider.tsx) | All trust levels use a shared step calculation anchored at the minimum. Pointer, keyboard and accessibility input produce the same value, label and accessibility readout. |
| [Date Reel](https://github.com/bilalgursen/liquid-glass/blob/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass/glass-date-reel.tsx) and [Search](https://github.com/bilalgursen/liquid-glass/blob/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass/glass-search.tsx) | The Gallery keeps fractional scroll input under Reduce Motion and commits after 150 ms of inactivity. The results divider fades over 200 ms independently of the height spring. Public date bindings retain their existing timing. |
| Action Button, Search and Select | Client code owns asynchronous work. The Gallery cancels stale Files lookups and resets the deployment clock. Select caps its reveal delay at the sixth visible row, matching the six-row viewport. |
| Focus and scaled triggers | The focus ring draws above the content. The four popup triggers keep their local lens geometry when an ancestor scales. [Anchor tests](../Tests/LoomGlassTests/GlassAnchorTests.swift) exercise both behaviors. |
| Carousel, rendering and site navigation | Keep the native Carousel, examples, branding and local changelog. Browser touch prediction and DOM text snapshots do not apply to AppKit and Metal. The upstream shaders, dependency files and license are unchanged. |

The [native keyboard and accessibility tests](../Tests/LoomGlassTests/GlassInteractionTests.swift) also cover two macOS improvements. Tab traverses a popover's interactive content, including the AppKit field editor. The public confirmation slider supports incremental previews and requires an explicit confirmation action. These are local extensions to the pinned release.

## Run the app

Run `swift run LoomGlassDemo` from the repository root on macOS 14 or later. Use the **Components** menu to open the introduction or any of the 22 pages. Press ⌘T to switch appearance, ⌘E for the live inspector and ⌘0 to return to the introduction.

```bash
swift run LoomGlassDemo
swift run LoomGlassDemo --editor
swift run LoomGlassDemo --check
swift run LoomGlassDemo --test
swift test
swift run LoomGlassDemo --export-shots ./Screenshots
./scripts/package-macos.sh demo
```

Packaging produces `dist/LoomGlass.app` and `dist/LoomGlass.app.zip` for the current Mac architecture. Open the app in Finder or run `open dist/LoomGlass.app`. It has an ad hoc signature for local use and no Apple notarization ticket. The script stages the signed bundle and ZIP, extracts the ZIP, verifies signatures, compares the bundled screens, fonts and licenses with source, checks shader and compiler resources, and runs the strict compiler and Loom fixtures before replacing the previous release. Packaged launches resolve the app's own resources, including Geist, [Cal Sans](https://github.com/google/fonts/tree/main/ofl/calsans) and [Geist Mono](https://github.com/google/fonts/tree/main/ofl/geistmono).

## Local recordings and reports

The [startup checks](#verify-startup) and [paired recordings](#reproduce-the-paired-recordings) write to the output folders you choose. Some comparisons also require recordings from an earlier build. The following filenames identify the results of the original comparison.

| Files | What to look for |
| --- | --- |
| `Launch.mp4`, `Component Tour.mp4` | Startup and all 22 pages in both themes, including the transition to Action Button. |
| `Rename Window.mp4`, `Rename Focus.mp4`, `Rename Selection.mp4` | Saving and cancelling edits, keyboard focus and selection contrast in both themes. |
| `Deployment Seam.mp4`, `Deployment Seam.csv` | The gallery success wave at normal and quarter speed, with frame checks. |
| `Deployment Replay.mp4` | The first of 14 deployment runs for each build, with a 2× detail view. |
| `Tabs Hover.mp4` | Cancellation when the pointer leaves Year while the mouse button is held down. |
| `Motion Fixes.mp4` | Eight comparisons of the React reference, previous app and current app at quarter speed. |
| `Motion Review.html` | Open in Chrome to inspect 44 paired videos, source files and measurements for each component. |

## Verify startup

ScreenCaptureKit recording requires macOS 15 or newer, a visible desktop and permission to record the target window. The recorder takes a single window ID or exact title and excludes the pointer and audio. Run these commands from the package root after building the ZIP.

```bash
swiftc -parse-as-library -target "$(uname -m)-apple-macos15.0" scripts/record-window.swift -o .build/record-window
swiftc -parse-as-library -target "$(uname -m)-apple-macos15.0" scripts/verify-launch.swift -o .build/verify-launch
launch="$(mktemp -d .build/launch.XXXXXXXX)"
ditto -x -k "dist/LoomGlass.app.zip" "$launch"
.build/verify-launch "$launch/LoomGlass.app" "$launch/Launch.mp4"
.build/verify-launch "$launch/Launch.mp4"
```

The first check opens a fresh instance through Launch Services, records only its window and closes that instance. The second command can check a previously recorded video. The measurement starts at the first available video frame. It cannot rule out a flash before the recorder attaches.

The menu tour and foreground rename checks use Accessibility. The tour reads the Components menu and opens every page in both themes. For a foreground window it also checks the heading in the accessibility tree. The video check finds changes in the title region, waits for 150 ms of stability, reads the title with Vision, and checks for both text and background pixels. The tour index (`Component Tour.csv`) keeps the actual heading times, including delays in background menu delivery. The separate first-frame check tests the caption and blue glass together throughout the Action Button transition. Use the default 1440 × 920 window for this test.

The rename check needs a foreground window and a Latin keyboard input source. It opens a new instance, presses the Dialog menu item, reads the focused selection and sends keystrokes only to that process. Its two edits stay in that instance.

```bash
.build/verify-launch --examples "$launch/LoomGlass.app"
.build/verify-launch --tour --index "$launch/Component Tour.csv" "$launch/LoomGlass.app" "$launch/Component Tour.mp4"
.build/verify-launch --tour "$launch/Component Tour.mp4"
.build/verify-launch --dialog "$launch/LoomGlass.app" "$launch/Rename Focus.mp4"
```

The examples check opens and closes all 22 menu entries in a new application instance. It also compares their titles with those in the Components menu. To exercise the independent order workflow, build and extract that app, then use its simulated failure, retry and undo flow.

```bash
./scripts/package-macos.sh orders
ditto -x -k "dist/LoomGlass Orders.zip" "$launch"
.build/verify-launch --orders "$launch/LoomGlass Orders.app" "$launch/Orders.mp4"
```

The [release-window check](../scripts/record-rename.swift) uses the same controller and text editor in a non-key window. It checks the initial selection, inserts text into that selection, sends Return and Escape to the test window and checks the saved value and restored focus. It also checks the field editor’s effective AppKit appearance after switching the page theme. Keyboard events stay within the test process. It requires window recording permission and the release build.

```bash
python3 scripts/verify-motion.py .build/raw local .build/demo-tools --steps build
.build/release/record-rename "$launch/Rename Window.mp4"
```

### Check deployment on the Introduction page

Use the default 1440 × 920 window and the extracted app from the startup check. The verifier needs Accessibility access. It scrolls the main column by one page, presses **Deploy to production** on the gallery tile, verifies **Deploying** and **Deployed**, then presses **Start over**. The Python check uses NumPy, Pillow, FFmpeg and ffprobe.

```bash
.build/verify-launch --deploy "$launch/LoomGlass.app" "$launch/Gallery.mp4"
python3 scripts/check-deployment-seam.py "$launch/Gallery.mp4"
```

To produce the side-by-side replay, record the earlier build the same way and pass its movie with `--before path/to/earlier.mp4 --out "$launch"`. The check reads every decoded frame from 250 ms before the visible rebound through the 4.18 s wave. It inspects a 96 × 33 px rectangle inside the button for rows that lose their blue fill and for sharp horizontal edges outside the lettering. The two checks can flag the same frame. The CSV counts each affected frame once. Only the replay resamples time.

## Reproduce the paired recordings

The browser driver bundles the upstream TSX files locally in production mode and loads the site's compiled stylesheet with the same three local typefaces as the app. The display headings, alarm prompt and calendar month use Cal Sans. Parameter names and code samples use Geist Mono. Body text and labels use Geist. Keep the machine awake with a visible desktop during both capture steps. The driver sets the Chrome viewport to 1440 × 920 at device scale 2. The expected captured Chrome window is 1442 × 1000, with the viewport beginning at y = 87. The Swift driver renders the product's Loom controller in a 1440 × 920 window.

The audit uses the Swift release objects, Python 3.10 or later with NumPy and Pillow, ffmpeg and ffprobe, Node, and installed Google Chrome. Expose `playwright-core`, `esbuild`, `react`, `react-dom`, `@ui-sdk/core`, `@ui-sdk/react`, `@hugeicons/react` and `@hugeicons/core-free-icons` through local packages or `NODE_PATH`. Use the compiled `styles-D-xVF1Os.css` with SHA-256 `fe43ffdd9a00cdac7ff23a37fe4c25bfb5e0bf0d53b6f14195c699f2666de4ce`.

Prepare the [pinned Git checkout](../AGENTS.md#tracking-upstream-changes) once. Reference capture checks the actual `HEAD` against [UPSTREAM_COMMIT](../UPSTREAM_COMMIT) and rejects local changes under `src/`. Leave `REFERENCE_REVISION` unset. To review newer commits, [compare the pin with main](https://github.com/bilalgursen/liquid-glass/compare/3b8629b422298e55943fdde44501746527aba93b...main) without moving the capture checkout.

Verify the stylesheet and typefaces before recording. The `css`, `font`, `display` and `mono` fields in the generated `react-styles.json` must match the files used for the run.

| Local typeface | SHA-256 |
| --- | --- |
| Geist.ttf | `73894e0448cae90a92b6c2f8732b7bb9acb7b94c418bff559dad4a18e1de9659` |
| CalSans.ttf | `b31c0963ea301e306f8feaf007f1f69d444830cd087b4e5e23dc5793e6c9ee21` |
| GeistMono.ttf | `7022da390e9b401ea35b722f8ed2376948e70add10954bc798839b4bfe17ef3f` |

```bash
export REFERENCE_ROOT="$PWD/.build/liquid-glass"
node scripts/check-upstream.cjs "$REFERENCE_ROOT"
export SITE_CSS=/path/to/styles-D-xVF1Os.css
shasum -a 256 "$SITE_CSS" Sources/LoomGlass/Resources/Fonts/*.ttf
run="$(mktemp -d .build/motion.XXXXXXXX)"
raw="$run/raw"
out="$run/review"
python3 scripts/verify-motion.py "$raw" release "$out" --steps build reference capture trials compare
python3 scripts/check-window-frames.py "$raw" release "$out" --trials
for i in {1..7}; do
  .build/release/record-controls button-pull-dark "$raw" "run$i" || break
done
python3 scripts/measure-plus-centering.py "$out/Button Plus.csv" "$raw/retina-button-pull-dark.mp4" \
  "$raw/release-button-pull-dark.mp4" "$raw"/run{1..7}-button-pull-dark.mp4
node scripts/measure-preview-resize.cjs "$raw" "$out"
python3 scripts/verify-motion.py "$raw" release "$out" --steps layout
node scripts/inspect-react-styles.cjs "$raw" "$out" 7
# Include earlier measurements and startup checks when available.
for file in "dist/Deployment Runs Before.csv" "dist/Carousel Layers Before.csv" \
            "dist/Preview Resize Before.csv" "dist/Badge Alignment Before.csv"; do
  if [ -f "$file" ]; then cp "$file" "$out/"; fi
done
if [ -n "${launch:-}" ]; then
  for file in "Launch.mp4" "Rename Focus.mp4" "Rename Window.mp4" "Component Tour.mp4" "Component Tour.csv"; do
    if [ -f "$launch/$file" ]; then cp "$launch/$file" "$out/"; fi
  done
fi
node scripts/build-motion-review.cjs "$out" "$REFERENCE_ROOT" "$out"
```

The run produces 132 React recordings and 132 Loom recordings across 66 scenarios and two appearances, plus 14 fresh deployment runs. Chrome and the native driver log the actual events. The clock in [recording-calendar.json](../scripts/recording-calendar.json) pins the calendar for Date Reel, the alarm, the card and the badge in recording mode. The app uses the system clock. Timers and gesture velocities continue to use monotonic time in both hosts.

The recorder applies the page theme before Chrome loads the demo. The initial theme matters because `GlassLens` reads the selected text color when it measures the tab. Changing the page to dark after React mounts can produce white DOM text and a dark canvas label on the same tab. The released comparison uses the original light recordings and a fresh pass over all 66 dark demos with the theme set before mount.

To resume, use the same paths and prefix and pass only the outstanding steps. The recorder checks the build, inputs, dimensions and duration. It preserves incomplete movies for inspection. Move an interrupted movie aside before retrying that scene. A fresh source tree, gesture plan or executable requires a new recording set.

The before-and-after edit uses the previous comparison folder and the corresponding new movies. With `--audit`, the optional earlier window crops `Rename.mp4` and `Stop.mp4` supply the old app column for those two scenes. Each column keeps the same time offset from capture start.

```bash
python3 scripts/build-motion-fixes.py "dist/Previous" "$out" --audit "dist/Previous"
python3 scripts/build-deployment-replay.py "dist/Previous" "$raw" "$out"
python3 scripts/build-rename-replay.py "dist/Previous/Rename Window.mp4" "$out"
python3 scripts/build-tabs-hover.py "$raw/retina-tabs-basic.mp4" "dist/Previous/Tabs Hover.mp4" "$raw/release-tabs-basic.mp4" "$out/Tabs Hover.mp4"
```

The selection report (`Rename Selection.csv`) samples the original non-key windows at matching times. It measures the 10th and 90th percentiles of luma inside the selected text, before the enlarged replay is rendered. Their difference on a 0–255 scale catches pale text on a pale system selection. The measurement is specific to these recorded words and this Mac’s rendering.

The review template lives in [scripts/motion-review.html](../scripts/motion-review.html). Its local links assume the reports, videos, launch clip and ZIP are together in `dist`, next to the source tree. Run `node scripts/check-motion-review.cjs` after publishing the new files. The check loads every movie in Chrome, steps through interaction markers in both appearances, verifies local links and all 22 component tables, and checks for overflow at desktop and phone widths.

### Reading the results

The historical measurements and per-component comparisons below used [Liquid Glass UI 3.4.17 at `329e7e77`](https://github.com/bilalgursen/liquid-glass/commit/329e7e77f36dfe5993fc92a1101bfb4672bc18ce). Their source links retain that revision. Use a fresh recording directory and the [current pin](../UPSTREAM_COMMIT) for new measurements.

`Window Frames.csv` checks for blank windows in the raw native movies before any cropping or pairing. Each row includes the source SHA-256 and the number of frames decoded. The check averages each 8 × 8 block to grayscale and ignores one block at the edges. It flags a frame if the lightest and darkest blocks differ by less than 40 levels on the 0–255 scale, if fewer than ten blocks are below 176 or if fewer than ten are above 80. These thresholds apply to this set of demos. The check can miss a blank panel inside a populated window and cannot see the time before capture begins.

The 220 pairs measure width, height and relative movement for one representative example per component, in five states and two appearances. A pair is within 1 pt when all four differences meet that tolerance. The review lists individual outliers. This count only describes layout. Use the videos and the separate lettering, reflection, timing and trajectory reports to judge motion and optical quality.

The two probes sample rest, 300 ms of hover, 200 ms of press, 340 ms more of hold and 700 ms after release. The Button, Slider, Slide to Confirm and Date Reel probes move the pointer during the hold. Chrome samples the actual DOM after real-time waits. The offscreen Loom probe advances the solver by the requested interval in steps of at most 1/60 s. Timers, font rasterization, panel lifetimes, glass shading and event delivery still require the independent window movies. The Slide to Confirm probes begin at the center of the same 88 × 88 thumb and verify that it follows a 34 point drag. The Input and Search rows measure the editor box. The extra side padding of a borderless NSTextField is outside this box.

`Preview Layout.csv` measures all 56 preview panels separately from the hosts. At 1440 × 920 the document column leaves 740 pt inside the borders. The desktop Stage has a 340 pt minimum height and 48 pt insets, with exceptions for the carousel axes and full-width cards.

The resize check (`Preview Resize.csv`) measures the left edge, width and height of those same previews while the native window moves through six sizes in both directions. Chrome runs the original TSX demos inside the flex containers and sidebar classes from `doc-page.tsx`. Below 1280 pt the right rail disappears and the 760 pt article gains equal margins. The scroll region still covers the full column. Resizing the host resets the geometry loop detector so a quick return to the previous size takes effect immediately. Earlier measurements (`Preview Resize Before.csv`) show both the offset at 1279 pt and the stale width on the return trip. Run the browser resize probe before the layout step to include these measurements.

### Toast

The [GlassToast source](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-toast.tsx) defines the regions, presentation and transitions. The UI SDK handles swipe recognition. The three Toast regions share `GlassToastHost`, `GlassToastAction`, and the gesture functions in `Screens/modules/glass_toast.loom`. The action uses the same Geist measurements and inline layout as a small `GlassButton`. Each region tracks the dragged notification by ID. The card, its Metal lens and the close button use the same translation.

`Toast Gestures Comparison.mp4` pairs fixed window crops on the original recording clocks. `Toast Gestures.csv` records card bounds at rest, during resistance, after return and during an allowed swipe. The last two columns are absolute displacement differences from each host’s initial position, in points. These measurements exclude the card background, text rasterization and the frames between samples.

`Toast Promise Comparison.mp4` plays the first upload, a failed upload and Retry in both appearances. The timing report (`Toast Promise.csv`) follows the front notification, measuring its result time and height. The shared [toast module](../Sources/LoomGlass/Resources/Modules/glass_toast.loom) drives the gather, card stack, delayed text fade and height change. A focused Retry pauses dismissal until focus leaves the notification region.

### Switch and Checkbox

The original comparison used the [Switch](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/controls/Switch.tsx) and [Checkbox](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/controls/Checkbox.tsx) demos from upstream [`7780238`](https://github.com/bilalgursen/liquid-glass/commit/7780238992b64e7938f45a8273a42c84c7e68f1c). New recordings use the [pinned reference](../UPSTREAM_COMMIT). Supply the built site stylesheet and a fresh output directory. The Chrome and Loom recorders expect a Retina display at 2× with room for a 1440 × 920 viewport. The recorder captures individual windows at one output pixel per point.

The eight recordings on each side cover pointer presses, a slow drag, a short flick, label activation, both themes and the four colors. The scripts check each resulting state. Set `--chrome-y` to the viewport center in the recorded Chrome window if its toolbar height differs. The videos pair frames from recording start, using their original presentation timestamps. The CSV reports mean absolute differences in 8-bit RGB values for fixed control and label crops, before enlarging the video for inspection. These numbers include differences in recording latency and antialiasing.

For the current recordings the Chrome viewport starts at row 87, so its center is at row 547. `Control Geometry.csv` measures translations of the resting controls and captions independently at 220 ms, in whole points within ±3 pt. `Control Motion.csv` and both videos retain the original positions. These offsets describe placement only. The lens brightness, text rasterization and timing still differ.

### Shared glass controls

The port follows [GlassActionButton](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-action-button.tsx), [GlassButton](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-button.tsx), [GlassLayer](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-layer.tsx) and [the engine](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/engine.ts). Each button computes its pose once. The lens, content and pointer target all use that pose. Hover can stretch the lens on two separate axes while the label grows uniformly. Pulling the host stretches both together.

| Responsibility | Implementation |
| --- | --- |
| Spring response, edge resistance, drag stretch, flash and pointer light | [glass_motion.loom](../Sources/LoomGlass/Resources/Modules/glass_motion.loom) |
| Lens bounds, droplet geometry, tint, palette, foreground contrast and Metal arguments | [glass_layer.loom](../Sources/LoomGlass/Resources/Modules/glass_layer.loom) and [GlassSurfacePass](../Sources/LoomGlass/Resources/Prelude/liquid-glass.prelude.loom) |
| GlassButtonHost and GlassButtonContent, group sizing, icons, baselines and action status | [glass_button.loom](../Sources/LoomGlass/Resources/Modules/glass_button.loom) |
| Preview stage minimum, desktop padding and full-bleed layout | [glass_preview.loom](../Demo/Gallery/Resources/Screens/modules/glass_preview.loom) |
| Menu rows, dividers, highlighting and tone inherited from the trigger | [glass_menu.loom](../Sources/LoomGlass/Resources/Modules/glass_menu.loom) |
| GlassField editor layout, overlay hints, resizing and overflow | [glass_field.loom](../Sources/LoomGlass/Resources/Modules/glass_field.loom) |
| Switch and checkbox captions, line boxes and optical baseline | [glass_controls.loom](../Sources/LoomGlass/Resources/Modules/glass_controls.loom) |
| Dialog footer sizing and transitions | [glass_dialog.loom](../Sources/LoomGlass/Resources/Modules/glass_dialog.loom) |
| Date Reel row geometry, velocity sampling and landing | [glass_reel.loom](../Sources/LoomGlass/Resources/Modules/glass_reel.loom) |
| Confirmation reflection, label placement and progress | [glass_confirmation.loom](../Sources/LoomGlass/Resources/Modules/glass_confirmation.loom) |
| Toast placement, action layout, axis lock, resistance, return and dismissal | [glass_toast.loom](../Sources/LoomGlass/Resources/Modules/glass_toast.loom) |
| Pointer capture, keyboard activation, per-host state and the display clock | [docs.loom](../Demo/Gallery/Resources/Screens/docs.loom) |

Loom modules provide pure functions, constants and views. Mutable state belongs to the screen. `stepGlassLayers` advances the active hosts and removes them when settled. Each host retains its own spring position, velocity and scroll drift. A second press lets the previous button finish its recoil and fade. Regrabbing a moving button keeps its momentum. GlassButton and GlassActionButton use the same `stepGlassPull` function. Use a distinct stable host index for each independent button. The screen allocates `glassCapacity` slots. Group items share their parent lens and keep their own tap targets, following [GlassButtonGroup](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-button-group.tsx).

Switch, Checkbox and Slider share `glassControlStep`. Pressure and the pointer light settle independently. On window deactivation, `cancelGlassInteraction` rolls back previews before Loom releases the pressed element. The shared `cancelPointerPress` path drops the pending tap and drag so a later mouse-up cannot activate the control.

Standalone buttons and split toolbar items share `GlassButtonContent`. The group sizes come from the shaped label, optional icon and gap, size-specific item padding, and outer body inset. The branch name uses Geist Medium. The split body uses the same `GlassSurface` light and release curve as a tinted button. Its oversized sampling area leaves space for the shadow without moving the pointer light. A toolbar wraps whole groups when they no longer fit. Dialog answers use the same label baseline with their own background and pressure transition.

Closing a Dialog, Select or Popover schedules `restoreTriggerFocus`. Loom restores the keyboard target without scrolling the old trigger into view. Keyboard navigation still reveals the next focused control.

Both button variants pass the same pose to the Metal surface and `GlassButtonHost`. The host positions the label, icon and hit target. Action buttons use `GlassDropletLayer` for the right edge. During an outside drag, pointer capture keeps the glass under tension and the arrow separates as soon as the pointer leaves. Releasing outside cancels the action. Deploy, cart, retry and payment share the same press, pull, flash and success pulse. Each demo owns the work and labels for its own phases.

`glassButtonWidth(label, height, bordered, icon)` measures a shaped Geist line with Core Text and adds the padding, border, icon and gap from `glass-button.tsx`. Use `bordered` for clear and outlined controls. A fixed CSS width or an icon-only square takes precedence over this measurement. `glassRowSpan`, `glassRowCenter` and `glassRowEnd` position and wrap rows using those advances.

The host keeps its layout width and height throughout a gesture. Like the centered inline flex row in [GlassButton](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-button.tsx), it centers the text advance together with the icon and gap. Loom rounds the Text layer width up and the remaining inset down. `glassContentInset` compensates for both, including on fixed-width buttons. A trailing icon uses the unrounded end of the text. The SVG path receives its own correction inside the view box. The transform scales the content and hit area once, independently of the lens springs. `glassLayoutCenter` accounts for the centered stack rounding down its placement so that fractional-width buttons still align with the Metal lens.

For a single clear button in an existing screen, use the same pose for both layers. The caller provides the backdrop and tap action.

```loom
let label = "Notify"
let h = glassButtonHeight("lg")
let pose = glassButtonPose(notifySlot,glassButtonWidth(label,h,true,true),h,sw*0.5,sh*0.5)
ZStack {
    GlassSurface(pose: pose,dark: isDarkTheme,light: glassSurfaceLight(pose),
        hovered: propsHoverIndex == pose.index,tint: 0.6,fill: isDarkTheme ? "#000000" : "#ffffff") {
        GlassGrid(sw: sw,sh: sh)
    }
    GlassButton(pose: pose,sw: sw,sh: sh,label: label,ink: .text,
        symbol: "bell",iconPosition: "start").onTap { triggerToastArrival() }
}
```

A pull also follows a moving page. `glassScrollStep` tracks the scroll offset and smooths the vertical velocity while held. On release the drift decays separately from the position spring, following [stepPull in the React engine](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/engine.ts#L2299). The fixed sample opts out. The Swift tests cover both icon positions through a press, drag and release, and a stationary pointer while the document scrolls under a small button, a wide one, a fixed one and Deploy.

Use `GlassButtonLayer` for a row sharing a backdrop. The Metal pass accepts four material codes and an optional fifth fully tinted pill. Reuse `GlassButton` for the individual labels. Pass `pull: false` for fixed buttons or `link: true` for a browser-style drag cancellation. The Date Reel presets, Input submit button, Dialog triggers, Toast controls and Sweep options follow the same interaction path. Action Button’s droplet and the reveal inside a toolbar remain specialized.

### Button and Button Group

Use the same screen, reference checkout and recorder binaries as in the controls section. Install `@hugeicons/react` and `@hugeicons/core-free-icons` for the reference demos. The two recorders replay `scripts/button-gestures.json` and `scripts/group-gestures.json` in light and dark themes. Run them sequentially with an empty capture directory.

```bash
d=.build/button-recordings
mkdir -p "$d"
for example in clear props tinted link scrim corners pull scroll relay edge group-basic group-split group-vertical; do
  for mode in "button-$example" "button-$example-dark"; do
    node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" "$d" "$mode" || exit 1
    .build/release/record-controls "$mode" "$d" release || exit 1
  done
done
python3 scripts/compare-buttons.py "$d" release "$d/review"
python3 scripts/measure-button-motion.py "$d" release "$d/review"
python3 scripts/compare-groups.py "$d" release "$d/review"
```

`Button Geometry.csv` records the differences in hit area centers and sizes relative to each stage. The ink columns compare visible label centers inside high-contrast controls. They are blank where background gradients, imagery or reflections make thresholding unreliable. At 200 ms, `Button Icons.csv` compares each inline SVG and label independently. `Split Button Alignment.csv` includes the same separate measurements for the main branch and Copy. A one-pixel displacement in either part fails the resting check even if the full row is centered.

`Button Group Motion.csv` includes measured glass centers, toolbar travel and zoom events. The split group check detects the silhouette in the MP4 so a shifted shader will fail even when all the hit areas are correct. `Split Button Alignment.csv` measures the content of each item at 200 ms, then samples the active group at 60 Hz. The comparison rejects a missing item, a shifted resting label, a correlation below 0.8 at rest or a gap over 150 ms in either interaction log. The Copy flash check measures the mean RGB level in a strip below the label every 100 ms from 2.4 to 4.2 seconds. It rejects a mean absolute error over 10 on a 0–255 scale. Open `dist/Motion Review.html` to inspect text and motion at reduced speed.

`Button Scroll.csv` records the displacement relative to the scrolling page and the transformed height. The same React Pull demo and Loom ruler are sampled at scroll offsets of 16 and 64 points with no pointer movement. Both retain their initial screen coordinates for the paired video. The comparison checks all eight samples in light and dark mode to within 0.15 pt. These are geometry measurements at four instants per theme, independent of the full frame comparison.

`Button Edge.csv` records the mid-return grab in both themes. The React and native recorders store input events and bounds in the `-bounds.json` files. The comparison retains each sample time and checks stable displacements without shifting the two time axes. A pointer press arrives in local coordinates in Loom. The shared pull solver projects that point through the current scale and translation before applying window-space deltas. The press flash retains its own local origin. Closed Select, Dropdown Menu, Popover and Menu triggers use the same transformation and the same growth limit of six points per side.

Each button row keeps one Metal pass and one backdrop during rapid handoffs. The row supplies each releasing button's flash, pressure and resting height to the same shader that draws the pressed button. The previous control can finish moving and fading without allocating a second Core Animation renderer. The extension is opt-in. Regular Loom shaders keep their original eight arguments.

`Button Relay.csv` compares rapid handoffs across the three Pull controls. After each drag the pointer releases, moves to another control and presses it 40 ms after release. The recorders sample the previous host while held and at 70 and 140 ms after release. The CSV reports its horizontal and vertical displacement, transformed height and Euclidean center error. The comparison checks the held geometry to 0.15 pt and allows 1.6 pt during recoil to accommodate one 60 Hz tick at peak speed. The final gesture returns to a moving control. Swift tests also verify regrabbing at 60 Hz and 120 Hz.

`Button Play Tracking.csv` checks the text and play icon over a long pull, its release and two quick taps. The raw values use the same timestamps and whole-pixel content match as `Button Alignment.csv`. A second estimate matches luminance gradients along four outer edges of the pill. The mean shift of each pair of opposing rims estimates glass motion independently of the label. Subtracting this motion gives `relative_dx` and `relative_dy`. Reflections affect this measurement. Inspect the minimum rim correlation and treat a row with `search_limit=1` as inconclusive for the lens position.

`Button Tracking.csv` covers the two round icons against the dark Pull stage. It estimates the visible lens center from the silhouette independently of the interior icon match, then reports the remaining difference in the icon position relative to that lens. Each row keeps both frame timestamps and the raw displacement. Thresholding and whole-pixel matching limit the accuracy of these estimates. The videos play at their recorded speed.

`Button Plus.csv` measures the white plus within each original dark Pull frame from 0.88 s up to 1.45 s. It uses the main take and seven additional app runs. Each row compares the same frame's glass and icon. The estimate uses the glass silhouette at five brightness cutoffs and the brightest row and column of the plus at seven cutoffs. The two spread columns report how far these estimates vary across cutoffs. The single-axis maximum is the larger absolute distance between the two centers in x or y. Subpixel values are estimates, sensitive to antialiasing and video compression.

`Button Tint.csv` compares each tint in the orange disk row at 200 ms. It reports the mean absolute RGB error and the difference in the green channel between two strips near the top of the lens. A clear lens reflects the light or dark stage around the disk. The check detects a flat rim or reversed contrast. Both the single-lens and row shaders sample the backdrop on either side of the rim. The glass surfaces, pill rows and control lenses opt in to sRGB mipmaps. Metal samples the backdrop at the light footprint and quantizes the cursor angle in half-degree steps. The window and its Loom view pass a single pointer event to the same sampler, including when a native editor receives the event.

The `content_dx` and `content_dy` columns measure the displacement of each label and icon together in stage coordinates, in pixels to the right and down from the browser reference. The script subtracts a local mean to remove background gradients and searches for the best normalized correlation within five pixels of the expected location. At 200 ms the check rejects any whole-pixel displacement on either axis or a correlation below 0.85. `Button Alignment.csv` uses the same comparison during gestures at 60 Hz. Each sample includes the timestamps of the two source frames and the zero-based frame number of the side-by-side movie. Open Button in the review page to jump to every sample exceeding one pixel on either axis. This is a stage-space comparison, so the lens moving at slightly different times can also move the label. A weak correlation or a peak at the search boundary calls for reviewing the recording. A matching offset alone cannot establish identical type, weight or scaling.

When the stage-space offset exceeds one pixel on a button with a calibrated silhouette in Props, Pull, Corners or Scrim, the same report estimates the movement of the glass separately. The script fills the central area to suppress the label, measures a soft silhouette at several brightness or color cutoffs, then reports the median horizontal and vertical movement. `max_threshold_spread` is the larger of the two ranges across cutoffs. The light plus button on the gray ruler has little contrast, so its estimate is especially sensitive to the cutoff. The estimates never change the raw values or which frames the review flags.

`Button Motion.csv` contains the shared-layer run. `dist/Previous/Button Motion Before Layers.csv` records the last version with a separate Play spring. `dist/Previous/Button Motion Before.csv` records the earlier version before the timing fixes. All three compare 48 gesture intervals over the seven demos in both themes. Each value is an average absolute difference of 8-bit RGB samples within the button and its shadow, evaluated at 60 Hz with the original capture times. The 95th percentile describes the worst frames within each interval. `Button Light.csv` traces luminance just below the label on Play and Read the docs. The measurements include differences in font rendering, capture timing and color management. They do not measure a percentage of visual fidelity.

The vendored Loom view updates its hover target after a captured drag ends. This lets the original button receive a fresh hover when the pointer returns. Keep this fix when updating Loom until it is supported upstream.

### Dialog

The native name editor inherits the scale and opacity of the panel. A key AppKit window can decline first responder status while the field is transparent. The opening animation sends a single selection request when the field becomes visible, and a cancelled opening clears the pending request. The shared button host supplies the radius for keyboard focus outlines, including the 16 pt custom corners. The ring moves with scrolling and leaves the trigger when the name editor takes focus. Its AppKit frame follows the untransformed ancestor bounds, so the field enters and exits with the glass. The regression test checks both directions and the visibility of the text before attachment.

The four examples share a pane, heading, description and action footer. The structure follows [GlassDialog](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-dialog.tsx). The Loom module [glass_dialog.loom](../Sources/LoomGlass/Resources/Modules/glass_dialog.loom) defines the action styles, text metrics, row layout and interruptible 150 ms transitions. The pane in [docs.loom](../Demo/Gallery/Resources/Screens/docs.loom) accepts a content slot and manages the backdrop, focus and answer events. The inline album keeps its own backdrop. The pane scales from 92% over 600 ms, while pressing an answer shrinks that answer to 97% around its center.

Use the recorder setup and dependencies from Button and Button Group.

```bash
d=.build/dialogs
mkdir -p "$d"
for example in basic alert stack inline; do
  for mode in "dialog-$example" "dialog-$example-dark"; do
    node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" "$d" "$mode" || exit 1
    .build/release/record-controls "$mode" "$d" release || exit 1
  done
done
python3 scripts/compare-dialogs.py "$d" release "$d/review"
```

Open Dialog in `dist/Motion Review.html` for four comparisons, each with 4.4 seconds per theme. The first press drags off Cancel or Not Now. The second commits the action. The trash example also toggles the checkbox. The recordings keep the original clocks, including capture latency. ScreenCaptureKit can stop delivering new frames when the window settles. The comparison holds the final frame in that case and records its original timestamp.

`Dialog Geometry.csv` compares centers and scale at rest, during the press, while held, after cancellation and during the final press. The album is measured relative to its own frame. The mid-transition samples can fall on different display ticks. `Dialog Motion.csv` reports RGB differences for the action area, including light from the page beneath it. Neither file scores the whole page.

### Date Reel

The English example uses six drums for month, day, year, hour, minute and AM/PM. [glass_reel.loom](../Sources/LoomGlass/Resources/Modules/glass_reel.loom) shares the row geometry, velocity samples, landing rules and spring integration from [GlassDateReel](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-date-reel.tsx). Each wheel commits on landing. Holding the minute wheel leaves the month free to finish and clamp the day to the length of that month. Presets and keyboard edits publish the new value immediately.

The date recorders use the same fixed local calendar from [recording-calendar.json](../scripts/recording-calendar.json). The comparison checks the displayed selections as well as the landing times. Outside recording mode the drums start from the current time.

```bash
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/reels date-reel-basic date-reel-basic-dark
for name in date-reel-basic date-reel-basic-dark; do
  .build/release/record-controls "$name" .build/reels tuned || exit 1
done
python3 scripts/compare-reels.py .build/reels tuned dist
```

`scripts/reel-gestures.json` stores press time, control index, vertical offset, hold duration and drag samples. Columns 0–5 are the drums and controls 6–8 are presets. The Chrome recorder logs the pointer events actually delivered by the browser. The Loom recorder replays their timing and travel if the log exists, and uses the original schedule otherwise. A small change in the last 60 ms of moves can change the selected hour when the projection is close to a rounding boundary. The comparison checks each displayed selection in order and all nine control bounds, with a tolerance of half a point for geometry.

In `Date Reel Motion.csv`, landing time is the last sample more than half a point from the nearest row, in milliseconds since gesture start. This metric also covers interrupted gestures. It uses the original DOM transforms and Loom positions. The summary timestamps start at recording readiness. The RGB errors use fixed regions sampled every 100 ms. The video keeps the original capture clocks. In `dist/Motion Review.html`, Date Reel has shortcuts to the intro, presets, flick, catch and stretch in each theme.

The drum integration uses elapsed frame time capped at 50 ms. Entry starts after 120 ms, with a further 70 ms between adjacent columns. The tests check the exponential glide and preset spring against elapsed time at 60 and 120 Hz.

### Badge and Card

The recorder runs all seven Badge examples and both Card examples in light and dark themes. Install the dependencies above and Hugeicons Free. Use the same display scaling for both windows. The Chrome center used here is (720, 547) in a 1442 × 1000 capture and the Loom center is (736, 460) in a 1440 × 920 capture.

```bash
demos=()
for name in badge-{basic,colors,palette,product,dock,tint,inline} card-{basic,widgets}; do
  demos+=("$name" "$name-dark")
done
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/surfaces "${demos[@]}"
for name in "${demos[@]}"; do
  .build/release/record-controls "$name" .build/surfaces final || exit 1
done
python3 scripts/compare-surfaces.py .build/surfaces final dist
```

The recorder moves the pointer off the badge before the demo mounts and checks the order of hover events. The Loom marquee uses a padded source canvas. The nearest solid parent fills that entire canvas before any nearby artwork and the badge tint are painted. For Beta, Live and Pro the parent is a colored tile. For the product example the album cover is a separate rounded rectangle. The earlier badge measurements (`Badge Alignment Before.csv`) capture the effect of using the stage outside each tile. The review compares the mean absolute RGB difference between time-averaged frames in six equal groups, one per tile and appearance. This separates persistent tint differences from the current position of the moving letters. Only the refracted result is clipped to the capsule. The same pointer samples that light the controls also turn the badge rims. Each sample keeps its own flow rate.

The Badge comparison includes a 4× detail below the complete stage. The script estimates cycles per second from the phase of the repeating white word in the orange lens. It samples five intervals at 0.15–0.80, 1.80–2.70, 3.35–3.85, 4.40–4.90 and 6.20–7.00 seconds. The examples alternate light and dark at 3.4 second intervals. Letterboxing hides unrelated headings.

`Badge Alignment.csv` estimates each stationary lens position independently of its scrolling label. The script averages matching time intervals at 60 Hz, fits the outline over a ±3 pixel search area and rejects an estimated shift over 1 pixel on either axis. It reports RGB differences in the middle of the lens on a 0–255 scale. The videos and per-frame color comparisons keep the original text phases.

The Card comparison tracks the centers of complete gaps between pills outside the cards. It uses a single time offset per theme to align two independently started animations. Playback remains at the recorded speed. The wallpaper widgets are static in both implementations. `Surfaces Motion.csv` also reports mean absolute RGB differences on the 0–255 scale. The masks cover the badge bounds, the two card rectangles or the full wallpaper. Word phase, font rendering and video compression affect these numbers. They measure local differences and cannot establish an overall fidelity percentage.

### Accordion

Open `dist/Motion Review.html` in a browser to review the local recordings. The player supports slow playback and stepping by 1/60 second. The two **App 整页** buttons jump to the verified title time in the packaged app's light or dark tour. A demo tab returns to the paired recording. Keep the MP4 files beside the HTML file.

The [upstream Accordion](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-accordion.tsx) has two motion models. Pill expansion follows a 450 ms cubic Bézier curve. The FAQ answers use a spring with stiffness 300 and damping 20. The tile gaps and corner radii follow the spring, including its overshoot. Both demos sample the grid with a radial frost shader.

Use the recorder and dependencies above. `scripts/accordion-gestures.json` lists the time of each press in milliseconds, the target and the expected open row. Both recorders check the selection at each step. The sequence includes reversing a step before the previous card finishes expanding and closing a tile before it settles.

```bash
demos=(accordion-basic accordion-tiles accordion-basic-dark accordion-tiles-dark)
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/accordion "${demos[@]}"
for demo in "${demos[@]}"; do
  .build/release/record-controls "$demo" .build/accordion release || break
done
python3 scripts/compare-controls.py .build/accordion --accordion
```

The two videos show light mode first and dark mode at 8.3 seconds. The comparison checks for a missing background before the first press. `Accordion Motion.csv` reports the mean absolute RGB differences inside the list area and in the surrounding region separately.

### Carousel

[GlassCarousel](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-carousel.tsx) has a vertical gallery and a horizontal row. Both use seven Loom scenes. The Swift motion model drives drag, projected release, snapping, keyboard steps, rotation and pause. The Metal pass bends the edges and splits the colour channels. The indicators share the glass row renderer and follow the active slide fraction. Reduced motion stops automatic rotation and applies selection immediately.

```bash
d=.build/carousel-recordings
mkdir -p "$d"
demos=(carousel-vertical carousel-vertical-dark carousel-basic carousel-basic-dark)
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" "$d" "${demos[@]}"
python3 scripts/verify-motion.py .build/raw local .build/demo-tools --steps build
for demo in "${demos[@]}"; do
  .build/release/record-carousel "$demo" "$d" native || break
done
python3 scripts/compare-carousel.py "$d" dist
python3 scripts/check-carousel-layers.py dist
```

Both recorders use `scripts/carousel-gestures.json`. `Carousel Motion.csv` keeps each host’s event timestamp. It measures translation both on the original clock and relative to the corresponding event. The carousel preserves velocity when a new target interrupts a glide. Its Metal pass uses texture gradients for the curved edges. `Carousel Pixels.csv` uses the two movies on their original timelines. The differences include frame scheduling, font rasterization and the browser’s input latency. Watch the vertical and horizontal tracks in Motion Review to see both the slide and the indicator at the same time.

`Carousel Layers.csv` checks the result of compositing translucent slides. The pre-fix run (`Carousel Layers Before.csv`) used the same checks and captured the double lettering and darkened cards before the texture clear. The Metal capture clears the destination on the same command queue as Core Animation before each render. The regression test moves a half-transparent rectangle across its former position and checks for stale alpha. In the paired videos, the check compares each neighboring card in two stationary intervals and the 95th percentile of the visible title width during the fast horizontal glide. The limits are 8 RGB levels and 3 pixels respectively.

### Action Button and Sweep

The gallery centres its preview below a 72 pt inset so the measured and painted positions agree. The earlier 36 pt visual offset moved the control while leaving the wave cutout behind. As in `glass-sweep.ts`, the ring and sparks keep their launch point. The host mask follows the current stage, snapped scroll position, pull and pressure. After a scroll or resize the lens releases the old viewport. The sharp and blurred samples remove the button's shadow before the live control casts it once, including the soft tail near **Start over**.

Use the recording setup above and make `@hugeicons/react` and `@hugeicons/core-free-icons` available to the reference build. Each comparison uses the [upstream demos at 329e7e7](https://github.com/bilalgursen/liquid-glass/tree/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/docs/demos) and the site's stylesheet. The release recorder sends mouse events to Loom and checks the state after each action.

```bash
demos=(action-button-basic action-button-reset sweep-basic sweep-options
       action-button-pull action-button-pull-dark sweep-pull sweep-pull-dark
       action-button-basic-dark action-button-reset-dark sweep-basic-dark sweep-options-dark)
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/actions "${demos[@]}"
for demo in "${demos[@]}"; do
  .build/release/record-controls "$demo" .build/actions release || break
done
python3 scripts/compare-controls.py .build/actions --actions
```

The four comparisons in `dist` show deployment and retry, payment and reset, the wave controls and two cancelled pulls in each theme. `scripts/action-pull.json` drives the same pointer path on both platforms. `Action Pull.csv` samples the transformed bounds every 10 ms. Centers are relative to the resting position. Width and height include stretch. The recorder checks for accidental activation and the comparison checks both drag endpoints and the settled position. Each scene runs for 8.3 seconds. `Actions Motion.csv` compares the fixed button region and surrounding content separately at 60 samples per second using presentation timestamps. The web demo runs in a standalone browser window, so the comparison measures the controls and the nearby wave. Open Action Button and click Deploy in the app to see the wave cross the full window.

The v3.4.17 [sweep](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-sweep.ts) leaves the page still while the action is pending. The examples wait 1,400 ms for deployment, 600 ms for payment or 300 ms for the preview. The centre wave then gathers for 250 ms and the side wave for 500 ms. `GlassWave.swift` evaluates the front, glow, clearing radius and particles on a single clock. `lg_sweep_wave` uses a snapshot of the outgoing page and a live texture of the new one. Displaced samples skip the trigger and colour inputs. The trigger stays live at the centre of a ring. Nested Metal images retain the window’s colour space during the transition.

The Metal transition uses two full-resolution page textures and separate Gaussian levels. [GlassWaveBlur.swift](../Sources/LoomGlass/GlassWaveBlur.swift) converts the reference radii to the window's scale. A compute pass downsamples the page, then a separable Gaussian filters it in both directions. The near radius is 7 units. The far radius is 10.8 for the ring and 18 for a side wave in dark mode. The light theme multiplies both far radii by 0.35 and clamps them to the near radius, so the two levels share a texture. The shader interpolates between levels per pixel. It reuses the previous page and invalidates the current levels when Loom captures new content.

In the options demo, the trigger's cast shadow belongs to the live control. Metal restores the grid behind that shadow when a side wave covers it. The runtime prepares the transition in the last 100 ms of pending work. The prepare pass leaves the visible page unchanged.

Both buttons use `glassActionMeasuredWidth` in [glass_button.loom](../Sources/LoomGlass/Resources/Modules/glass_button.loom). It measures an unbroken label in Geist Semibold at 15 pt, rounds to a whole point as the React sizer does, and adds a 24 pt leading inset. The icon slot moves from 78 to 42 pt on its own clock. The label follows the CSS width transition over 300 ms after measurement. The browser's ResizeObserver and view transition can start on different frames from the Loom update. The 700 ms release sample for payment lands in this transition. The amount uses a shaped line of 36 pt Geist Semibold with tabular figures and −0.9 pt tracking. The native label layout preserves the glyph shapes and positions each cluster from that line.

The comparison checks the cart button for clipping and reports timing, geometry and color separately.

- `Action Input.csv` keeps the down, up, pending and first display sample times on both clocks.
- `Action Captions.csv` measures the leading inset and vertical center of the words during resizing. Text begins 24 pt from the leading edge while the icon slot contracts.
- `Sweep Timing.csv` repeats the browser release measurement seven times per theme. Each row preserves the actual click-to-sample delay and the age of the width transition. The original 220 measurements stay in the review.
- `Sweep Progress.csv` compares those same repeats against a second native run. The probe advances Loom at 60 Hz and reads the time since the new label was measured. Each Chrome sample is paired with the closest native transition age, irrespective of the button size. The report retains the two elapsed times, both transformed rectangles and the original width error. This isolates width interpolation from differences in when each host starts its transition.

- `Action Bounds.csv` measures the transformed button width and height for 550 ms of pending and 1,600 ms of success. Raw errors preserve the two recording clocks. Relative errors align the first sample of the corresponding state on each platform. Start deltas in milliseconds keep any response lag visible. The tables give the mean (MAE) and 95th percentile (P95) of the absolute errors in points.

- `Sweep Lettering.csv` compares the order amount and caption before payment at 0.22 s and after settlement at 5.95 s in both themes. A 3 pt search in each direction estimates the offset separately from the unshifted RGB error.
- `Sweep Underline.csv` measures the median and peak contrast of a one-pixel rule in the area below the caption between 1.88 and 2.19 seconds. The return timestamp marks the sustained crossing of half the settled contrast. The upstream canvas draws glyphs without the CSS underline, so Metal leaves that decoration on the live page underneath the lens.
- `Wave Phases.csv` compares the success state, visible wave interval and the largest gap between video frames from press through the crest. It also checks for gaps in the running app's state samples from press until the wave finishes. These intervals cover the fading trail even when the movie holds a still frame.
- `Wave Timing.csv` locates the maximum mean difference between the strongest and weakest RGB channels outside the button over 900 ms after the expected launch. A positive delta means the native peak came later.
- `Wave Color.csv` compares a 40 × 6 pt strip of settled button fill from 3.8 to 5.2 seconds. The strip sits above the lettering. The comparison catches a double conversion to the display gamut while a button is nested inside the wave.

When a visible control first mounts, `lg_surface`, `lg_control_lens` and `lg_pill_row` render the initial pose with their normal Metal fragment in the same transaction as the text. Loom removes that temporary cover as soon as the first live drawable arrives. This keeps labels from appearing alone while the backdrop capture starts.

The native surface keeps the first frame in its original layer transaction. The pending phase initially draws the saved page at display scale. The next change captures the live page into its own texture, so the old page remains available for refraction. Theme changes and waves that are already in motion capture the new page immediately. It requests one subsequent Metal drawable on a worker and presents from the main queue using the current geometry. A pending backdrop capture takes priority over presentation. The renderer releases an unused drawable after the interaction settles.

Repeated launches (`Deployment Runs.csv`) and the earlier run (`Deployment Runs Before.csv`) cover light-mode deployment. Each process replays the same input in a fresh release window. A timer samples application state on the main thread while ScreenCaptureKit records the window. The report retains late runs. A gap above 150 ms, a missing reset, a late result, or a wave duration more than 120 ms from the model flags the run for inspection. A gap between two main-thread samples is a responsiveness check. The video records visual changes independently.

```bash
d=.build/deployment-runs
mkdir -p "$d"
for n in {1..14}; do
  .build/release/record-controls action-button-basic "$d" "trial$n" || echo "Inspect trial $n"
done
python3 scripts/measure-deployment-runs.py "$d"/trial{1..14}-action-button-basic-wave.json --output "$d/runs.csv"
```

In Sweep, select a direction and a palette, or click a color to edit it with Loom's color picker. Play captures the current settings for one transition. Changing a stop during playback updates the code example and the next transition. The payment example keeps its own green palette.

### Input and Search

Use the same recording setup, with `@hugeicons/react` and `@hugeicons/core-free-icons` available to the reference build. The recorder runs the original `glass-input-basic` and `glass-search-basic` examples. Input covers empty, malformed and valid submissions and editing after success. Search waits for the four droplets, types `n`, accepts Notes with Tab, opens it with Return, then searches for `xyz` and clears with Escape.

```bash
demos=(input-basic search-basic search-flow input-basic-dark search-basic-dark search-flow-dark)
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/fields "${demos[@]}"
for demo in "${demos[@]}"; do
  .build/release/record-controls "$demo" .build/fields release || break
done
python3 scripts/compare-controls.py .build/fields --fields
```

The Loom driver sends text and key events to the recorded AppKit window without making it the key window. macOS may hide the insertion caret there. The separate foreground recording linked above covers selection, typing, Return and Escape in the earlier focus fix.

The extra `search-flow` run opens Nawawi forty hadith.pdf. [GlassSearch](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-search.tsx) measures its placeholder with ResizeObserver. The native version compares Core Text advances with the field’s measured room. The glass spring and the padding transition run independently. The text area narrows from 388 to 170 points over 500 ms and expands over 248 ms. Quick uses 250 and 200 ms. The 40 point gap and the two 14 point fades come from the reference. Reduced motion keeps the clipped hint still.

`Search Flow.csv` reports the first active sample from the browser and native traces and separately measures the motion of glyphs in the two videos. It matches a text region between successive timestamps by normalized correlation. The trace clocks start with the input scripts, while video times come from the encoded frames. The measured speed uses the video timestamps. Each interval covers about one second at a resolution of one pixel.

The native editor and placeholder share one text area. The host cancels the borderless NSTextField inset for the four Search and Input instances. [GlassSwap](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-layer.tsx) animates changes between Subscribe and Subscribed. GlassSwapLabel keeps the glyphs on the same shaped line as the resting label. It staggers letters by 10 ms and changes opacity, blur and brightness over 400 ms, or 250 ms at Quick tempo. Reduced motion uses a 150 ms fade.

The three comparisons in `dist` run at the recorded speed, light mode first and dark mode at 8.3 s. `Fields Motion.csv` measures the header and the error or results area separately. Each sample compares fixed regions at the same elapsed time. Cursor blinking, AppKit text rendering and the delay between starting capture and sending input all contribute to the error.

### Slide to Confirm

Metal draws the stop, check, send and progress marks on the same drawable as the thumb. The reflection is sampled relative to the track and includes the surrounding color under the lens. The release tests step the animation at both 60 and 120 Hz.

[GlassSlideToConfirm](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-slide-to-confirm.tsx) drives two demos. [glass_confirmation.loom](../Sources/LoomGlass/Resources/Modules/glass_confirmation.loom) shares the lens, text measurement, shimmer, label shift and trailing status inset. The bare track mirrors its real neighbour through the same Metal sampling functions as buttons. The alarm and Send marks use the interruptible transition in `glass_motion.loom`. Their color takes 150 ms to change. The bare mark also has a 200 ms glow.

Use the recording dependencies above, including the Hugeicons packages used by the alarm demo. The recorder loads the original `glass-slide-to-confirm-mirror` and `glass-slide-to-confirm-compact` examples with the site stylesheet. Each pair in `scripts/confirm-gestures.json` gives milliseconds after pressing and horizontal displacement as a fraction of the thumb's travel. The first gesture pulls against the starting edge, pauses at 61% and releases. The second flicks forward to 72%. Both demos reset automatically.

```bash
demos=(slide-to-confirm-mirror slide-to-confirm-compact slide-to-confirm-mirror-dark slide-to-confirm-compact-dark)
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/confirmation "${demos[@]}"
for demo in "${demos[@]}"; do
  .build/release/record-controls "$demo" .build/confirmation release || break
done
python3 scripts/compare-controls.py .build/confirmation --confirmation
```

`dist/Confirmation Comparison.mp4` shows 8.3 seconds per example, first in light mode and then in dark mode. The comparison uses the initial track center of each window so that the changing clock stays outside the measurement. The two columns of errors in `Confirmation Motion.csv` cover the track with its rim and shadow, and the central text band including the thumb when it crosses. The recorded Chrome viewport center is at y = 547, measured from the stationary alarm button and stop symbol. `Confirmation Motion Before Layout.csv` uses this same origin with the previous native recording.

`Confirmation Alignment.csv` covers the initial mark and label, pending or stopped state, final status and check, reset and Snooze. The comparison requires a zero whole-pixel shift and correlation of at least 0.8 at these sample times. It measures orange in the mirrored rim by summing positive red minus blue over the upper half of the lens and again over the inner band. Both measurements exclude the Snooze button itself. At three times during the hold, the total must be within 15% of the reference and the inner band within 25%.

### Slider

The two recorders use the same pointer paths and expected values in `scripts/slider-gestures.json`. Times are milliseconds from recording start, positions are percentages of the track and each move gives the elapsed milliseconds since pressing and the horizontal displacement in points. Run with the dependencies above.

```bash
demos=(range-slider range-slider-dark range-slider-colors range-slider-colors-dark)
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/sliders "${demos[@]}"
for demo in "${demos[@]}"; do
  .build/release/record-controls "$demo" .build/sliders release || break
done
python3 scripts/compare-controls.py .build/sliders --slider
```

`dist/Slider Comparison.mp4` shows Brightness in light and dark mode for six seconds each, followed by 4.3 seconds per theme for the four colors. The Brightness recording covers a two-point drag, jumping to the track, reversing between both endpoints and tapping near each edge. The left side runs the original React demo. The right side runs the native Loom control. The recording begins before the first gesture and retains the original timing. `Slider Motion.csv` measures fixed regions around the tracks and the labels separately. Both include still periods. Use `--chrome-y` if Chrome's viewport center differs from 548.

### Tabs

Use the same recorder and dependencies as above. Choose a fresh folder for each recording run.

```bash
demos=(tabs-basic tabs-basic-dark tabs-hold tabs-icons tabs-vertical tabs-hold-dark tabs-icons-dark tabs-vertical-dark)
node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" .build/tabs "${demos[@]}"
for demo in "${demos[@]}"; do
  .build/release/record-controls "$demo" .build/tabs release || break
done
python3 scripts/compare-controls.py .build/tabs --tabs
```

`dist/Tabs Comparison.mp4` puts the original demo on the left and Loom on the right. Each section runs for 6.8 seconds at the recorded speed. The sections cover Range, a long press starting from rest, Layout and Tools in both appearances. The gestures include quick reversals, cancellation by leaving the track across its short axis, selection and dragging. `dist/Tabs Motion.csv` records the two presentation timestamps and separate RGB errors for the control and its associated content. The default Chrome viewport center for Tabs is at y = 548 in the capture. Use `--chrome-y` for other window layouts.

The [Tabs implementation](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-tabs.tsx) applies a 200 ms color transition and disables it while the glass is moving. The three Loom tab groups share the same easing and keep the current color if the pointer reverses mid-transition. A captured drag checks the location against the tab frames, including gaps. The recorder delivers the move to both the window and the Loom view, since a non-key window may skip view dispatch.

For Range in each theme, `Tabs Motion.csv` measures the Day, Week and Year labels. It uses the 4.5th percentile for dark ink and the 95.5th for light ink, calculated from the mean RGB channel value inside each text box. The Day and Week checks require a visible contrast increase of at least 30 levels on the 0–255 scale when selected. This catches a stale canvas color after the two quick taps, after cancellation and at the end of the drag.

In the cancel gesture, the pointer leaves Year at 2.48 s and the button lifts at 2.61 s. The check requires a visible hover change and a return to neutral during the intervening hold. The review buttons jump to the gesture and preserve its local frame when switching between themes.

### Menu and Dropdown Menu

The two recordings follow the v3.4.17 [popup implementation](https://github.com/bilalgursen/liquid-glass/blob/329e7e77f36dfe5993fc92a1101bfb4672bc18ce/src/components/liquid-glass/glass-popup.tsx). Both themes use the same gestures and original capture clocks. The white tinted toolbar trigger keeps a light panel in a dark window. Standalone menus follow the page theme.

```bash
d=.build/menus
mkdir -p "$d"
python3 scripts/verify-motion.py .build/raw local .build/demo-tools --steps build
for demo in menu-basic menu-sides menu-options dropdown-menu-basic dropdown-menu-stretch dropdown-menu-group; do
  for mode in "$demo" "$demo-dark"; do
    node scripts/record-controls-reference.cjs "$REFERENCE_ROOT" "$SITE_CSS" "$d" "$mode" || exit 1
    .build/release/record-menu "$mode" "$d" || exit 1
  done
done
python3 scripts/compare-menus.py "$d" --paired
```

`Menu Motion.csv` and `Dropdown Menu Motion.csv` report the first video timestamp when the panel is within 20% of its open or closed appearance. Each recording uses its own two reference frames at 300 ms and 1550 ms. The scan includes only pixels changing more than 35 RGB levels on average between those frames. The result depends on text clarity, shadow contrast and the recording clock. It does not measure input latency. The region follows the settled browser panel bounds, so nearby article content may also affect the RGB error.

### Select and Popover

The React and Loom drivers run both the pointer and keyboard paths in light and dark mode. The pointer test presses the trigger at 650 ms, releases at 735 ms, selects Express or Tomorrow morning, opens the control again and dismisses it with an outside click. The keyboard test uses Down, Down, Return for Select and Return, Tab, Escape for Popover. The button label and panel content share the reveal phase.

`Select Comparison.mp4` and `Popover Comparison.mp4` use the original clocks. Each appearance contains five seconds of pointer interaction followed by three seconds of keyboard interaction. `Popup Motion.csv` preserves the raw distance error and also measures the difference after aligning the half-open crossing. This separates input and display latency from changes in panel shape.

## The 22 Liquid Glass components

| # | Component | Export / Primitive | Signature Optical & Physical Behavior |
|---|-----------|--------------------|---------------------------------------|
| 1 | **Button** | `GlassButton` / `GlassLayer` / `GlassSurface` | Clear edge refraction, studio + cursor rim light, press `GLOW`+`LIGHT`, rubber-band gel pull, `< 6 pt` `COHESION` smooth union |
| 2 | **Action Button** | `GlassActionButton` / `GlassDropletLayer` | The arrow merges on press and separates on cancellation. Deployment launches a centered blue wave. The other examples reset after success or offer a retry after failure. |
| 3 | **Tabs** | `StageTabs` + `StageTabsVertical` | The selection magnifies labels in transit and settles frosted. The distance digits turn on independent drums. |
| 4 | **Badge** | `GlassBadgePrimitive` / `StageBadge` | Capsule glass badge with `"Live ▪ Live"` flowing underneath (`3.5×` hover acceleration) and rim letter refraction |
| 5 | **Slide to Confirm** | `StageSlideToConfirm` | Bare alarm track whose held clear glass thumb mirrors the flat `#f97316` orange `Snooze` button above it (`mirrorStrength = 1.15`) |
| 6 | **Card** | `StageCard` (`lg_dual_cards`) | `Weather` (`176×176`) & `Calendar` (`256×176`) cards with 32-tap golden-angle Poisson radial frost, `1.5×` vibrancy, `85%` light / `62%` dark cover over sliding vivid pills |
| 7 | **Slider** | `GlassRangeSliderPrimitive` / `StageSlider` | The thumb stretches and refracts the track under pressure. The digit drums follow changes in slider direction. |
| 8 | **Switch** | `GlassSwitchPrimitive` / `StageSwitch` | Knob swells into clear refracting glass while crossing the track, then settles frosted white |
| 9 | **Checkbox** | `GlassCheckboxPrimitive` / `StageCheckbox` | Rounded-square & circular options drawn beneath permanent clear refracting glass caps with warm bottom caustics |
| 10 | **Select** | `StageSelect` (`mode = 6` `GOOEY`) | Options popup swells out of trigger on a peaked liquid neck (`lg.gooeyNeck`) that thins at the waist and snaps cleanly |
| 11 | **Button Group** | `StageButtonGroup` (`lg_pill_row`) | Hover labels, overflow menu, five shared split bodies and vertical zoom controls with arrow-key navigation |
| 12 | **Dropdown Menu** | `StageDropdownMenu` | `"Options ▾"` and toolbar overflow expand in place. `Actions` stretches on a liquid neck that reverses when dismissed. |
| 13 | **Popover** | `StagePopover` + `ReminderOverlay` | The trigger expands into a centered reminder card. After a selection, the card shrinks to fit the new label and the letters fade back in sequence. |
| 14 | **Menu** | `StageMenu` | Independent springs for reach and size along each axis. Includes `Move to ▸`, four opening directions and a View menu with checkbox and radio items. |
| 15 | **Search** | `StageSearch` (`mode = 7` `BUD`) | Four layer droplets separate when idle and merge on input. The results divider fades as soon as the panel starts closing. |
| 16 | **Input** | `StageInput` | Frosted email capsule with whole-field shake, overlapping validation messages and a Subscribe button that lights up on press. The example sets `clearable={false}` |
| 17 | **Dialog** | `GlassDialogContent` + `DialogFooter` | Rename a board, answer a three-action draft alert, empty the trash or open a sharing pane that dims only the album. |
| 18 | **Accordion** | `StageAccordion` + `StageAccordionTiles` (`lg_accordion`) | The first variant has five expanding `Pillars` pills + circular `↑`/`↓`/`×` glass buttons; The second variant has 4 parting rounded FAQ tiles |
| 19 | **Toast** | `StageToast` (`lg_toast_gather`) | Inward `leanPage` gather pinch + outward chromatic shockwave ripple + 3D stacked frosted toast pile expanding into `Show less / Clear` list |
| 20 | **Date Reel** | `StageDateReel` | Six cylindrical drums and three presets. With Reduce Motion, each drum displays the nearest row while accumulating precise scroll input. |
| 21 | **Carousel** | `StageCarousel` + `GlassCarousel.swift` + `lg_carousel_bend` | Seven slides in vertical and horizontal layouts support drag, scrolling, keyboard steps and automatic rotation. |
| 22 | **Sweep** | `StageSweep` + `StageSweepOptions` (`lg_sweep_wave`) | Payment gathers the page toward the button and releases a green ring. The interactive example supports four edges and a center origin, six palettes, four editable color stops and reverse navigation. |

---

## Project Layout

- `Sources/LoomGlass/LiquidGlassMetalShaders.swift` — 9 custom Apple Metal `LOOM_LAYER_EFFECT` fragment shaders (`lg_surface`, `lg_control_lens`, `lg_dual_cards`, `lg_pill_row`, `lg_accordion`, `lg_toast_gather`, `lg_sweep_wave`, `lg_field_fade`, `lg_carousel_bend`).
- `Sources/LoomGlass/GlassWave.swift` and `GlassCarousel.swift` — Wave timing, particles, drag and snap dynamics for the Loom stages.
- `Sources/LoomGlass/LiquidGlassPhysicsEngine.swift` — Analytical damped harmonic springs & Loom host library `lg`.
- `Sources/LoomGlass/GlassLibrary.swift` — Light and dark `LoomTheme` tokens, typography scale, prelude loader, and compiler configuration.
- `Demo/Gallery/LiquidGlassRuntimeController.swift` — Runtime view controller, `LoomEditorBrowserWindow` launcher, and 2× Retina Metal screenshot exporter.
- `Sources/LoomGlass/Resources/Prelude/liquid-glass.prelude.loom` — Shared Loom primitives and the control context.
- `Sources/LoomGlass/Resources/Modules/glass_*.loom` — Shared glass layers, motion, button sizing, typed fields, transitions and component layout.
- `Demo/Gallery/Resources/Screens/modules/catalog_data.loom` — Metadata and guidance for all 22 components.
- `Demo/Gallery/GalleryExamples.swift` — Standalone sample loading, copyable code and properties from the public declarations.
- `Demo/Gallery/Resources/Prelude/liquid-glass.prelude.loom` — Demo-specific documentation layout and chrome.
- `Demo/Gallery/Resources/Screens/docs.loom` — Main interactive `/docs` 3-column application and all 22 component stages.
- `Demo/Gallery/Resources/Screens/docs.test.loom` & `docs.mock.json` — Automated Loom fixture tests & Light/Dark scenarios.
- `Tests/LoomLiquidGlassTests/` — XCTest coverage for the runtime, gesture handling, shaders, wave model, carousel and layout.
