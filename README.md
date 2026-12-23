# LoomGlass

English · [简体中文](README.zh-CN.md) · [MITNC-1.0](LICENSE)

LoomGlass is a macOS component library for [Telegram Loom](https://github.com/TelegramMessenger/Loom). It brings [22 glass components](#component-index) from the React project [bilalgursen/liquid-glass](https://github.com/bilalgursen/liquid-glass) to native macOS apps. Declare your interface in Loom and handle application events in Swift. AppKit manages text input and Metal renders the glass.

The repository also includes a native demo app. Its layout, navigation and interactive examples follow the [Liquid Glass UI website](https://liquidglass.onemorethink.dev/) and its [component documentation](https://liquidglass.onemorethink.dev/docs). The app runs locally without a browser or web view.

## Quick start

Use macOS 14 or later and Swift 5.9 or later. The full glass effects require a Metal device. Run the following command from the directory containing [Package.swift](Package.swift).

```sh
swift run LoomGlassDemo
```

| Goal | Where to start |
| --- | --- |
| Explore the gallery | Open a page from the introduction or the **Components** menu. Press ⌘T to switch themes, ⌘E for the inspector and ⌘0 to return home. |
| Try a single component | Open a window from **LoomGlass Examples**. The **Code** tab shows the same [standalone Loom screen](Demo/Gallery/Resources/Examples/). |
| Use the library in an app | [Add a local dependency](#add-loomglass-to-an-appkit-app), link the `LoomGlass` product and write `import "glass:ui"` in your Loom file. |
| Load dynamic screens | [Choose a trust level](#choose-a-trust-level) for the source before compiling it. |
| Try an order workflow | Run `swift run --package-path Examples/Orders Orders`. The [Orders example](Examples/Orders/README.md) simulates failure, retry and undo using local data. |

## Upstream reference

The component baseline is [Liquid Glass UI v3.4.28](https://github.com/bilalgursen/liquid-glass/tree/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass) at commit [`3b8629b422298e55943fdde44501746527aba93b`](https://github.com/bilalgursen/liquid-glass/commit/3b8629b422298e55943fdde44501746527aba93b). The motion comparison tools check the reference checkout against [UPSTREAM_COMMIT](UPSTREAM_COMMIT). The LoomGlass demo has its own version, `0.0.1`. SwiftPM uses the bundled Loom runtime. Building the library or running the demo requires no React checkout.

[Compare the baseline with upstream main](https://github.com/bilalgursen/liquid-glass/compare/3b8629b422298e55943fdde44501746527aba93b...main) · [Track upstream changes](AGENTS.md#tracking-upstream-changes) · [Reproduce motion comparisons](Demo/README.md#reproduce-the-paired-recordings)

## Add LoomGlass to an AppKit app

Place this checkout or the extracted source package next to your app. The example assumes the directory is named `LoomGlass`. Adjust the relative path if needed. Keep `Vendor/Loom` with the package. It contains the Loom extensions for named modules, component bindings, editor completions and native animation. If your workspace already includes Loom, use a single copy across the workspace.

Here is a minimal `Client/Package.swift`. For an existing project, merge the dependency, product and resource entries into your manifest.

```swift
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Client",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "LoomGlass", path: "../LoomGlass")],
    targets: [
        .executableTarget(
            name: "Client",
            dependencies: [.product(name: "LoomGlass", package: "LoomGlass")],
            resources: [.copy("Preferences.loom")]
        )
    ]
)
```

### Declare the screen in Loom

Save this as `Sources/Client/Preferences.loom`. The switch edits a reminder preference. Saving emits an event to Swift. When Swift reports success, a wave expands from the button. Changing the switch makes the button available again.

```loom
import "glass:ui"

state reminder = false
state phase = "idle"
state revision = 0

on saved() {
    phase = "success"
    revision += 1
}

GlassSweep(id: "feedback", trigger: revision, anchor: "save") {
    VStack(spacing: 28) {
        GlassSwitch(id: "reminder", isOn: $reminder, label: "Due date reminders",
            disabled: phase == "pending").onChange { phase = "idle" }
        GlassActionButton(id: "save", label: "Save", phase: phase,
            pending: "Saving", success: "Saved").onTap {
                phase = "pending"
                emit("savePreference", reminder)
            }
    }
}
```

### Mount the screen in AppKit

Create a `Preferences` instance in your window controller and retain it for the lifetime of the window. `GlassScreen` manages the view, events and system appearance. This example uses `UserDefaults` for local storage. For an asynchronous service, call `send` on the main thread once the result arrives, as in the Orders example.

```swift
import AppKit
import LoomGlass

@MainActor
final class Preferences {
    let screen: GlassScreen

    init(window: NSWindow) throws {
        guard let file = Bundle.module.url(forResource: "Preferences", withExtension: "loom") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        screen = try GlassScreen(
            contentsOf: file,
            frame: window.contentLayoutRect,
            initialState: ["reminder": .bool(UserDefaults.standard.bool(forKey: "reminder"))]
        )
        screen.onEvent = { [weak screen] event, values in
            guard event == "savePreference", let enabled = values.first else { return }
            UserDefaults.standard.set(enabled.isTruthy, forKey: "reminder")
            DispatchQueue.main.async { [weak screen] in screen?.send("saved") }
        }
        window.contentView = screen.view
    }
}
```

For a complete app entry point, see the [Orders app delegate](Examples/Orders/Sources/Orders/main.swift). It shows how to load resources and manage the window lifetime. In Xcode, use `Bundle.main` for app resources and `Bundle.module` for SwiftPM target resources. If you assemble an `.app` manually, follow the [packaging script](scripts/package-macos.sh). Copy `LoomGlass_LoomGlass.bundle`, `Loom_LoomCompiler.bundle`, `Loom_LoomUI.bundle` and your own resources into `Contents/Resources`.

## Choose a trust level

The host sets `trust` before compilation. `import LoomGlass` exposes `GlassTrust`, an alias for Loom’s `LoomTrust`. The default is `.app` for compatibility with bundled screens. **Explicitly select a restricted level for external source.**

| Level | Source | Available host functions |
| --- | --- | --- |
| `.app` | Trusted code shipped with the app | Includes app-only functions and custom Metal effects |
| `.user` | Screens the host lets a user edit | `.public` and `.user` functions, excluding sensitive functions |
| `.untrusted` | Other externally supplied screens | Only `.public` functions, excluding sensitive functions |

Load a screen directly with `try GlassScreen(source: source, trust: .user)` or `try GlassScreen(contentsOf: file, trust: .untrusted)`. To embed a dynamic screen in a trusted one, compile it separately and retain the returned `GlassScreen`.

```swift
@MainActor
func mountUserPage(_ source: String, in parent: GlassScreen, frame: NSRect) throws -> GlassScreen {
    let document = try GlassDocument(source: source, trust: .user)
    let child = try GlassScreen(document: document, frame: frame)
    parent.view.addSubview(child.view)
    return child
}
```

- `GlassScreen(document:)` preserves the document’s trust level. Parent and child screens have separate state, control IDs and `onEvent` handlers. Validate event names, argument types and permissions before acting on an event from a dynamic screen. Avoid forwarding arbitrary events to the parent.
- `GlassDocument(contentsOf:trust:)` resolves relative imports from the entry file’s directory. For inline source with relative imports, pass a dedicated directory to `GlassDocument(source:trust:directory:)`. Imported modules use the same trust level. A compilation failure throws an error and never elevates privileges.
- All three levels support `import "glass:ui"` with the same 22 component signatures, defaults and bindings. Restricted screens use [built-in Loom materials and controls](Sources/LoomGlass/Resources/Restricted/glass_ui.loom) and native text fields. `GlassSweep` renders its content without a wave, `GlassBadge` keeps the label still and popups adapt to the available space. Custom refraction, spring deformation, `lg`, `glassUI` and `glass:layer` require `.app`.
- In an editor or custom host, pass the same trust level to `GlassLibrary.completionData(directory:trust:)`, `makeLibraries(trust:)`, `loadPreludeSource(trust:)` and `makeContext(dark:trust:)`. Reserve the `__glass` prefix for the component runtime.

## State and events

- Give every control a stable, nonempty string `id` unique within its screen. Derive list IDs from a stable key, for example `"paid-"+order.number`. Multiple screens can share a compiled `GlassDocument` while keeping independent state.
- Bind writable state with `$name`. For example, `GlassSwitch(id: "notify", isOn: $notify)` updates `notify` before calling `.onChange`. For a list item or computed value, pass the expression and handle the write with `.onChange { rows[i] = newValue }`.
- A custom `.onTap` or `.onChange` replaces the default callback. Call `emit` explicitly to notify Swift. A matching Loom `on event(...)` handler receives the event first. Unhandled events reach `screen.onEvent`.
- Write state with `try screen.set("phase", "pending")` or `try screen.set(["phase": "success", "revision": 2])`. Batch writes validate all state names first. Read with `screen.value("phase")`. Calling `screen.send("saved")` invokes `on saved()` in Loom and returns `false` if there is no matching handler.
- Set `appearance` to `.system`, `.light` or `.dark`. Set `reduceMotion` to `true` or `false` to override the system preference, or `nil` to follow it. Use `try screen.validateIDs()` to check for empty or duplicate IDs after changing a list.
- Use `import g from "glass:ui"` and call `g.GlassButton(...)` to avoid naming conflicts. Read compiler diagnostics from `document.warnings`.

| Default event | Arguments | Trigger |
| --- | --- | --- |
| `glassPressed` | `id` | Pressing a button, an idle action button or an interactive card |
| `glassChanged` | `id, newValue` | Changing a value, selection or bound presentation state |
| `glassSubmitted` | `id, text` | Pressing Return in an input or search field |
| `glassConfirmed` / `glassCancelled` | `id` | Confirming a dialog, cancelling, pressing Escape or dismissing via the backdrop when allowed |
| `glassToastAction` | `id` | Pressing the toast’s action button |

`GlassInput` and `GlassSearch` hide placeholders while an input method is composing text. They update the binding and fire `.onChange` when the composition commits. Cancelling composition restores the placeholder in an empty field.

## Component index

Each link opens a standalone `.loom` screen. See [glass:ui](Sources/LoomGlass/Resources/Modules/glass_ui.loom) for every parameter and default, or open **Code** and **API reference** in the demo. The motion descriptions assume `.app` trust. Indices start at zero, dimensions are in points and durations are in seconds.

| Component example | Parameters and behavior |
| --- | --- |
| [GlassButton](Demo/Gallery/Resources/Examples/button.loom) | `label`, `symbol`, `color`, `size`. Press, drag out and release to see the spring return. |
| [GlassActionButton](Demo/Gallery/Resources/Examples/action-button.loom) | Set `phase` to `"idle"`, `"pending"` or `"success"`. On failure, return to idle and update the label. |
| [GlassTabs](Demo/Gallery/Resources/Examples/tabs.loom) | `items`, `selection`, `symbols`. Click or drag between up to 32 tabs. |
| [GlassBadge](Demo/Gallery/Resources/Examples/badge.loom) | `label`, `color`, `tint`, `moving`. The label can scroll continuously. |
| [GlassSlideToConfirm](Demo/Gallery/Resources/Examples/slide-to-confirm.loom) | Bind `confirmed`. Release at or beyond 90%, press Space or Return, or invoke the named accessibility action to confirm. |
| [GlassCard](Demo/Gallery/Resources/Examples/card.loom) | `width`, `height`, `radius` and a content slot. Keep `interactive: false` when children have independent controls. |
| [GlassSlider](Demo/Gallery/Resources/Examples/slider.loom) | Decimal steps start at `minimum`. The last step can end at `maximum` even on an uneven range. Use `step: 0` for continuous adjustment. |
| [GlassSwitch](Demo/Gallery/Resources/Examples/switch.loom) | `isOn`, `label`, `description`. Click or drag to toggle. Disabling the switch cancels the current drag. |
| [GlassCheckbox](Demo/Gallery/Resources/Examples/checkbox.loom) | `checked`, `label`, `circle`. |
| [GlassSelect](Demo/Gallery/Resources/Examples/select.loom) | `items`, `selection`. Use `-1` for the placeholder. Supports keyboard selection and opening upwards. |
| [GlassButtonGroup](Demo/Gallery/Resources/Examples/button-group.loom) | `items`, `selection`, `symbols`. The default `-1` means no selection. Supports up to 32 items. |
| [GlassDropdownMenu](Demo/Gallery/Resources/Examples/dropdown-menu.loom) | `label`, `items`, `symbols`. Read the action index in `.onChange`. |
| [GlassPopover](Demo/Gallery/Resources/Examples/popover.loom) | Use `presented: $open` for controlled visibility. Tab and Shift-Tab visit controls in the content slot. Escape returns focus to the trigger. |
| [GlassMenu](Demo/Gallery/Resources/Examples/menu.loom) | `symbol`, `items`. Set `destructive` to the index of an action to highlight. |
| [GlassSearch](Demo/Gallery/Resources/Examples/search.loom) | `text`, `placeholder`. The screen handles filtering. |
| [GlassInput](Demo/Gallery/Resources/Examples/input.loom) | `text`, `symbol`, `clearable`. The native editor supports input methods such as Chinese IMEs. |
| [GlassDialog](Demo/Gallery/Resources/Examples/dialog.loom) | `presented`, `title`, `message`, `confirm`, `cancel`. Place the dialog above the content in the root `ZStack`. |
| [GlassAccordion](Demo/Gallery/Resources/Examples/accordion.loom) | `expanded`, `title`, `height`. Height specifies the expanded content area. |
| [GlassToast](Demo/Gallery/Resources/Examples/toast.loom) | `presented`, `message`, `action`. Dismisses after three seconds by default. Use `duration: 0` to keep it open. |
| [GlassDateReel](Demo/Gallery/Resources/Examples/date-reel.loom) | Pass `date` as `[year, month, day]`. Append hours and minutes for `showsTime: true`. Days adjust to Gregorian month boundaries. |
| [GlassCarousel](Demo/Gallery/Resources/Examples/carousel.loom) | `items`, `selection`, `vertical`, `slot slide(item,i)`. Supports up to 100 pages. |
| [GlassSweep](Demo/Gallery/Resources/Examples/sweep.loom) | Wrap the content and change `trigger` to start a wave. Set `anchor` to a button ID or `direction` to a starting edge. |

Selectors and menus read up to 100 items and scroll beyond six rows. `GlassSelect` and `GlassMenu` open below the trigger by default and can flip upwards. `GlassDropdownMenu` and `GlassPopover` expand from the trigger and shift inward near window edges. All four accept `placement: "top"` or `"bottom"`. A parent `.clip()` can cut off a popup. Use `slot backdrop` on `GlassButton` and `GlassCard` to supply a refraction background.

On `GlassSlideToConfirm`, arrow keys and accessibility adjustments move the thumb by 10 percentage points. Page Up and Page Down move it by 25. Home and End preview the endpoints. Even at 100%, previewing leaves `confirmed` unchanged. Disabling the control cancels a pending preview or drag. Re-enabling it before release cannot revive that gesture.

## Animation and gestures

Importing `glass:ui` lets the runtime manage control registration, frame scheduling and layers. [Demo/App](Demo/App/main.swift) owns the app entry point, windows and menus. [Demo/Gallery](Demo/Gallery/) owns the documentation, examples and page animations. To debug the public components in isolation, use **LoomGlass Examples** or run Orders.

- [Loom templates](Sources/LoomGlass/Resources/Modules/glass_ui.loom) declare structure, content slots, keyboard and accessibility semantics, and initial appearance. Lists and bindings keep their original scope. Explicit gesture overrides run in Loom.
- The [interaction controller](Sources/LoomGlass/GlassInteraction.swift) tracks active controls per window. After Loom handles hit testing, drag thresholds and cancellation, Swift handles built-in presses, hover, drags and scrolling. Changes still flow through bindings and `.onChange`. The native editor manages composition, selection and focus.
- [Swift presentation code](Sources/LoomGlass/GlassPresentation.swift) advances active controls on display callbacks. It updates [buttons and waves](Sources/LoomGlass/GlassSurfaceMotion.swift), [compound controls](Sources/LoomGlass/GlassControlMotion.swift) and [popups](Sources/LoomGlass/GlassPopupMotion.swift). When a button moves or scales, its mask follows the Metal outline for that frame. The wave origin stays fixed.
- [Loom’s native presentation API](Vendor/Loom/Sources/LoomUI/NativePresentation.swift) synchronizes element styles, Core Animation layers and Metal parameters. It can apply transforms, opacity and material parameters directly. Changes to size, text or masks can require a combined layout and drawing pass. Loom also handles initial mounting, structural changes and data updates.
- Idle controls have no individual timers. With Reduce Motion enabled, drags still track the pointer and transitions go straight to the target state.

## Loading and state updates

A `GlassDocument` can back multiple screens at any trust level. Only `.app` uses the in-process document cache. It matches UTF-8 bytes, resolves relative imports again and checks module contents. Screens using custom libraries or SVG recompile.

`GlassScreen.set` validates state names. An unchanged write returns immediately when there is no pending update. A value change updates the affected bindings and effects. Insertion, removal, reordering and theme changes also reconcile the tree. A slider on a fixed track can update its fill rectangle directly.

The app packaging script compiles the gallery to `LoomGlassGallery.loomb` before signing. The packaged `--check` command recompiles the source and verifies the bundled document. Source builds and the editor read the Loom files.

### Benchmark a change

Use the same [benchmark driver](scripts/benchmark-updates.swift) for both source trees. Replace `/path/to/original/LoomGlass` with your earlier checkout and choose two empty output directories.

```sh
./scripts/benchmark-glass.sh /tmp/glass-before /path/to/original/LoomGlass 7 --updates
./scripts/benchmark-glass.sh /tmp/glass-after . 7 --updates
python3 scripts/compare-updates.py /tmp/glass-before /tmp/glass-after
```

Each round warms up, then records eight document loads or 64 updates. `documentRepeat` loads unchanged source and `documentChanged` varies the initial text. Both exclude mounting. The update tests use equal-sized offscreen windows with a slider, switch, text, rectangle and 0, 36, 144 or 360 idle buttons.

`slider` measures the synchronous write. `sliderFrame` also advances one 120 Hz step, commits and flushes Core Animation. Timings are in microseconds and exclude GPU completion. The comparison matches operation, button count, round and sample number, then reports the median, P95 and mean. Each `frames.csv` also covers the 30 animation scenarios below.

## Development and packaging

```sh
swift run LoomGlassDemo --check
swift run LoomGlassDemo --test
swift test
swift run --package-path Examples/Orders Orders --check
./scripts/package-macos.sh demo
./scripts/package-macos.sh orders
python3 scripts/package-library.py
python3 scripts/check-library.py
```

- `dist/LoomGlass.zip` contains the SwiftPM sources, vendored Loom, both READMEs, agent instructions, upstream pin, demo, Orders, tests and scripts. It excludes build caches, recordings and app binaries.
- The [client check](scripts/check-library.py) extracts the ZIP into a temporary directory, checks that both READMEs have identical code examples, and builds a fresh client from those snippets. It tests all three trust levels and nested screens, runs Orders and checks that neither client links the gallery or inspector.
- `dist/LoomGlass.app.zip` and `dist/LoomGlass Orders.zip` contain apps built for the current Mac architecture. They have local ad hoc signatures and no Apple notarization. Packaging extracts each archive, verifies signatures and resources, then runs the app checks before replacing the previous build.
- [Library tests](Tests/LoomGlassTests/) cover independent windows, module resolution, bindings, native input, taps and drags, popups, date boundaries, carousels, waves and Orders. [Gallery tests](Tests/LoomLiquidGlassTests/) cover standalone examples, gallery behavior and reference dimensions.
- [The library](Sources/LoomGlass/) depends only on LoomCore, LoomCompiler and LoomUI. The gallery keeps the inspector, navigation, sample products, preset times, automatic retries and multistep animations in [Demo/Gallery](Demo/Gallery/).

## Reproduce the historical performance comparison

Versions 1.1.0 and 1.2.0 refer to earlier LoomGlass library benchmarks. Version 1.2.0 retained the 22 public components, parameter order, defaults and callbacks from 1.1.0. The upstream React project and the demo app use separate version numbers.

Run the [same driver](scripts/benchmark-glass.swift) against LoomGlass 1.1.0 and your checkout in a graphical Mac session with Metal. Use the original 1.1.0 `Before.zip` from the benchmark report or an extracted source directory. Choose an empty output folder. Install Python 3, NumPy and Pillow. Recording also requires macOS 15 or later, screen recording permission, FFmpeg and ffprobe.

```sh
./scripts/verify-hybrid.sh "/path/to/Before.zip" "/tmp/glass-run" --live --record
open "/tmp/glass-run/report/index.html"
```

- Each scenario warms up and runs seven release rounds by default. Set `GLASS_HZ=60` or `GLASS_HZ=120` to select a display. With both displays connected, replace `--live` with `--both` to sample both. Omit `--live` and `--record` for fixed-clock timing, pixel and shader checks.
- The driver compares 22 individual controls and eight combined or stress scenarios at fixed time steps. It exports 2× PNG frames in both themes, with three sample points for the grid and Reduce Motion cases. Frame timings include input, animation, rendering submission and flushing. Screenshot capture runs separately. Display callbacks do not measure GPU completion or actual frame rate.
- The [comparison script](scripts/compare-glass.py) checks 4,310 image pairs, the continuity of the confirmation mark, button and wave mask geometry, and evaluation counts under sustained load. The [recording check](scripts/check-glass-sweep.py) also detects gaps, sharp edges, moving lower edges and stale shadows. Match OS, fonts and display scaling for pixel comparisons.

## License

LoomGlass's original code and documentation are available under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE), © 2026 foreverzmy. This [source-available license](https://github.com/the-shop/mitnc) permits commercial use, modification and redistribution subject to its terms. Section 2 excludes Anthropic, PBC and the other parties defined there.

### Third-party licenses

The distribution includes license notices for [Loom](Vendor/Loom/LICENSE), [Liquid Glass UI](Sources/LoomGlass/Resources/Liquid-Glass-UI-LICENSE.txt), [Hugeicons](Sources/LoomGlass/Resources/Hugeicons-LICENSE.txt), [Geist and Geist Mono](Sources/LoomGlass/Resources/Fonts/Geist-LICENSE.txt) and [Cal Sans](Sources/LoomGlass/Resources/Fonts/CalSans-LICENSE.txt).
