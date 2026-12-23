# Working on LoomGlass

LoomGlass is a native macOS component library for [Telegram Loom](https://github.com/TelegramMessenger/Loom). It ports the controls in [bilalgursen/liquid-glass](https://github.com/bilalgursen/liquid-glass) to Loom, Swift, AppKit and Metal. The demo app adapts the [official website](https://liquidglass.onemorethink.dev/) and its [docs](https://liquidglass.onemorethink.dev/docs). Use the pinned source for reproducible comparisons. The live site may already have changed.

## Start here

Run commands from the package root on macOS 14 or later with Swift 5.9 or later. Use a graphical session with Metal for rendering checks. The SwiftPM dependency is local to `Vendor/Loom`. Building and testing the native app does not require Node or a React checkout.

```sh
swift build --target LoomGlass
swift run LoomGlassDemo
swift run LoomGlassDemo --editor
swift run --package-path Examples/Orders Orders
```

- [Sources/LoomGlass](Sources/LoomGlass/) is the reusable library. Keep it independent of `LoomGlassGallery`, `LoomTools` and app-specific state. [GlassScreen.swift](Sources/LoomGlass/GlassScreen.swift) defines the screen lifecycle and host API. [GlassLibrary.swift](Sources/LoomGlass/GlassLibrary.swift) resolves modules, resources and trust policies.
- [Demo/App](Demo/App/main.swift) owns AppKit startup, windows, menus and CLI options. [Demo/Gallery](Demo/Gallery/) owns the documentation shell, inspector, page state and comparison scenes. Preserve intentional local choices such as the LoomGlass branding, integrated window header, local changelog and absence of sponsor links, GitHub stars and release badges.
- [Demo/Gallery/Resources/Examples](Demo/Gallery/Resources/Examples/) supplies both the Code tab and standalone sample windows. [Examples/Orders](Examples/Orders/) is an independent SwiftPM client of the public product.
- `Vendor/Loom` contains local compiler and runtime changes. Check the library and gallery first. Keep any required runtime changes narrow and cover them with a regression test.

## Tracking upstream changes

[UPSTREAM_COMMIT](UPSTREAM_COMMIT) pins Liquid Glass UI v3.4.28 at [`3b8629b422298e55943fdde44501746527aba93b`](https://github.com/bilalgursen/liquid-glass/commit/3b8629b422298e55943fdde44501746527aba93b). The LoomGlass app version is independent. [Compare the pin with upstream main](https://github.com/bilalgursen/liquid-glass/compare/3b8629b422298e55943fdde44501746527aba93b...main) for a quick review.

For the first comparison, use a separate, unused directory. Keep the reference checkout detached at the pin.

```sh
export REFERENCE_ROOT="$PWD/.build/liquid-glass"
git clone --filter=blob:none --no-checkout https://github.com/bilalgursen/liquid-glass.git "$REFERENCE_ROOT"
git -C "$REFERENCE_ROOT" switch --detach "$(cat UPSTREAM_COMMIT)"
node scripts/check-upstream.cjs "$REFERENCE_ROOT"
```

For subsequent checks, set `REFERENCE_ROOT` to that checkout. Fetching updates the remote refs while leaving the working tree at the baseline. Resolve the candidate once so the review remains reproducible if `main` advances.

```sh
base=$(cat UPSTREAM_COMMIT)
git -C "$REFERENCE_ROOT" fetch origin
candidate=$(git -C "$REFERENCE_ROOT" rev-parse origin/main)
printf '%s -> %s\n' "$base" "$candidate"
git -C "$REFERENCE_ROOT" log --oneline "$base..$candidate"
git -C "$REFERENCE_ROOT" diff --stat "$base" "$candidate"
git -C "$REFERENCE_ROOT" diff "$base" "$candidate" -- src/components/liquid-glass src/docs src/site src/routes src/styles.css
```

1. Report both full SHAs. Separate control behavior, shaders and accessibility changes from site navigation, examples and copy. Check dependencies and license changes in the full diff. Keep the pin unchanged for a review-only task.
2. When adopting an upstream change, map the affected files to the library, gallery and tests. Preserve intentional macOS behavior. Record what was ported, what was skipped and why. A partial backport can cite an individual commit without advancing the project baseline.
3. For an explicit baseline upgrade, update `UPSTREAM_COMMIT`, the references in both root READMEs, this guide and [Demo/README.md](Demo/README.md) together. Use commit permalinks for the new reference and retain the original provenance of historical results. Check out the new SHA in the dedicated clone, rerun the affected tests and use a fresh output directory for [paired recordings](Demo/README.md#reproduce-the-paired-recordings). Verify the stylesheet and font hashes when regenerating the comparisons.

## Editing conventions

- Follow the surrounding Swift and Loom code. Keep AppKit view work on the main actor. Use stable, nonempty control IDs and reserve `__glass` for runtime state.
- Keep the signatures, parameter order, defaults and bindings in [Modules/glass_ui.loom](Sources/LoomGlass/Resources/Modules/glass_ui.loom) and [Restricted/glass_ui.loom](Sources/LoomGlass/Resources/Restricted/glass_ui.loom) aligned. For API changes, update the standalone examples, gallery metadata, tests and both component indexes.
- The host selects trust before compilation. Use `.app` only for trusted bundled code. Preserve `.user` and `.untrusted` restrictions through imports and nested screens. Validate host events at the boundary.
- Keep [README.md](README.md) in English and [README.zh-CN.md](README.zh-CN.md) in Simplified Chinese. Keep their three Swift snippets and single Loom snippet identical and in order. [check-library.py](scripts/check-library.py) builds a client from those blocks.
- Keep generated builds and recordings in `.build/` or `dist/`.
- Use [MITNC-1.0](LICENSE) for original LoomGlass work. Keep the project license and the separate third-party notices in source and app distributions.

## Verification and packaging

Choose checks that exercise the change. The gallery check compiles the docs and standalone screens and verifies the Metal pipelines. The fixture suite drives the gallery. XCTest covers the library in [Tests/LoomGlassTests](Tests/LoomGlassTests/) and the gallery in [Tests/LoomLiquidGlassTests](Tests/LoomLiquidGlassTests/).

```sh
swift run LoomGlassDemo --check
swift run LoomGlassDemo --test
swift test --filter GalleryExamplesTests
swift test --filter GlassTrustTests
swift test
swift run --package-path Examples/Orders Orders --check
```

For documentation or distribution changes, rebuild the source archive before testing its extracted clients. For app packaging, the scripts verify the ad hoc signature, bundled resources and extracted executable.

```sh
python3 scripts/package-library.py
python3 scripts/check-library.py
./scripts/package-macos.sh demo
./scripts/package-macos.sh orders
```

The source ZIP is `dist/LoomGlass.zip`. The application archives are `dist/LoomGlass.app.zip` and `dist/LoomGlass Orders.zip`. For a requested Codebase merge request, use `bytedcli codebase mr create` with the user’s target branch passed via `--base`.
