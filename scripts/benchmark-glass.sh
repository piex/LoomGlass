#!/bin/bash
# Run the exact same Swift driver against a reference checkout and the current one.
# Usage: ./scripts/benchmark-glass.sh OUT_DIR [PACKAGE_ROOT] [RUNS] [--pictures|--dense] [--live] [--record] [--trace] [--updates]
set -euo pipefail
here="$(CDPATH= cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
out="$(CDPATH= cd "$1" && pwd)"
cd "${2:-$here/..}"
if [[ "${GLASS_USE_BUILD:-}" != 1 ]]; then
    swift build -c release --target LoomGlass
fi
release="$(swift build -c release --show-bin-path)"
inter=.build/out/Intermediates.noindex
access="$inter/LoomGlass.build/Release/LoomGlass-t.build/DerivedSources/resource_bundle_accessor.swift"
map="$inter/GeneratedModuleMaps/LoomAtomic.modulemap"
objects=()
for target in LoomCore LoomUI LoomCompiler LoomGame LoomWireBytes LoomAtomic LoomTiledImport; do
    if [[ -f "$release/$target.o" ]]; then objects+=("$release/$target.o"); fi
done
if [[ ! -f "$access" ]]; then
    access="$release/LoomGlass.build/DerivedSources/resource_bundle_accessor.swift"
    map="$release/LoomAtomic.build/module.modulemap"
    for target in LoomCore LoomUI LoomCompiler LoomGame LoomWireBytes LoomAtomic LoomTiledImport; do
        for file in "$release/$target.build/"*.o; do
            if [[ -f "$file" ]]; then objects+=("$file"); fi
        done
    done
fi
bin="$(mktemp -d "$out/.bench.XXXXXXXX")"
trap 'rm -rf "$bin"' EXIT
for bundle in LoomGlass_LoomGlass Loom_LoomUI Loom_LoomCompiler; do
    ln -s "$release/$bundle.bundle" "$bin/"
done
swiftc -O -whole-module-optimization -parse-as-library -module-name GlassBench -package-name LoomGlass \
       -target "$(uname -m)-apple-macos14.0" -I "$release" -Xcc "-fmodule-map-file=$map" \
       Sources/LoomGlass/*.swift "$access" "$here/benchmark-glass.swift" "$here/benchmark-live.swift" \
       "$here/benchmark-updates.swift" "${objects[@]}" -o "$bin/benchmark"
# A previously mounted shader is still eligible for refresh until AppKit
# drains its transactions. Isolate benchmark scenes in their own process.
if [[ "${3:-3}" -gt 0 ]]; then
    "$bin/benchmark" --list > "$bin/catalog"
    test -s "$bin/catalog"
    while IFS= read -r name; do
        GLASS_FILTER="$name" "$bin/benchmark" "$bin" "${3:-3}"
        if [[ ! -e "$bin/combined" ]]; then head -n1 "$bin/frames.csv" > "$bin/combined"; fi
        tail -n+2 "$bin/frames.csv" >> "$bin/combined"
    done < "$bin/catalog"
    mv "$bin/combined" "$out/frames.csv"
fi
for option in "${@:4}"; do
    case "$option" in
        --dense|--pictures) "$bin/benchmark" "$out" 0 --pictures "$option" ;;
        --live) "$bin/benchmark" "$out" 0 --live ;;
        --trace) GLASS_FILTER=ActionInSweep,GlassSlideToConfirm "$bin/benchmark" "$out" 0 --trace ;;
        --updates)
            echo 'operation,buttons,run,sample,cpu_us' > "$bin/updates.csv"
            for rows in 0 9 36 90; do
                "$bin/benchmark" "$bin" "${3:-3}" --updates "$rows" >> "$bin/updates.csv"
            done
            mv "$bin/updates.csv" "$out/updates.csv"
            ;;
        --record)
            swiftc -parse-as-library -target "$(uname -m)-apple-macos15.0" "$here/record-window.swift" -o "$bin/record"
            GLASS_FILTER=ActionInSweep GLASS_RECORDER="$bin/record" "$bin/benchmark" "$out" 0 --record
            ;;
        *) echo "Unsupported option $option" >&2; exit 2 ;;
    esac
done
