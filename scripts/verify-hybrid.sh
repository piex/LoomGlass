#!/bin/bash
# Compare an unmodified LoomGlass 1.1.0 package and this checkout on the same Mac.
# Usage: scripts/verify-hybrid.sh REFERENCE OUT_DIR [--live|--both] [--record]
set -euo pipefail
if [[ $# -lt 2 ]]; then
    echo "Usage: $0 REFERENCE OUT_DIR [--live|--both] [--record]" >&2
    exit 2
fi
here="$(CDPATH= cd "$(dirname "$0")" && pwd)"
py="${PYTHON:-python3}"
"$py" -c 'import numpy, PIL'
reference="$1"
mkdir -p "$2"
out="$(CDPATH= cd "$2" && pwd)"
shift 2
for folder in v1 v2 report; do
    if [[ -e "$out/$folder" ]]; then
        echo "Choose a new output directory to avoid mixing data with $out/$folder" >&2
        exit 1
    fi
done
options=(--trace)
both=0
live=0
for option in "$@"; do
    case "$option" in
        --live) live=1 ;;
        --both) live=1; both=1 ;;
        --record)
            command -v ffprobe >/dev/null && command -v ffmpeg >/dev/null || exit 1
            options+=(--record) ;;
        *) echo "Unknown option $option" >&2; exit 2 ;;
    esac
done
work="$(mktemp -d "$out/.source.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
if [[ -f "$reference" ]]; then
    test "$(shasum -a 256 "$reference" | cut -d' ' -f1)" = 350144bf5386d900f1aa0b745924f093c16242ba53811da138dbfaf307783105 || {
        echo "Expected the original 1.1.0 ZIP. Pass an unpacked package path for a local build." >&2
        exit 1
    }
    ditto -x -k "$reference" "$work"
    reference="$work/LoomGlass"
fi
test -f "$reference/Package.swift"
unset GLASS_FILTER GLASS_USE_BUILD
if [[ $live == 1 ]]; then options+=(--live); fi
if [[ $both == 1 ]]; then export GLASS_HZ=60; fi
for version in v1 v2; do
    root="$reference"
    if [[ "$version" == v2 ]]; then root="$here/.."; fi
    "$here/benchmark-glass.sh" "$out/$version" "$root" "${RUNS:-7}" "${options[@]}"
    if [[ $both == 1 ]]; then
        GLASS_HZ=120 GLASS_USE_BUILD=1 "$here/benchmark-glass.sh" "$out/$version/120" "$root" 0 --live
        mv "$out/$version/120/display.csv" "$out/$version/display-120.csv"
        rmdir "$out/$version/120"
    fi
done
mkdir -p "$out/report"
"$py" "$here/check-glass-api.py" "$reference" "$here/.." > "$out/report/api.json"
# The two independent offscreen drivers use fixed time steps. Run these
# together after all measurements, so encoding never enters a timed pass.
GLASS_USE_BUILD=1 "$here/benchmark-glass.sh" "$out/v1" "$reference" 0 --dense &
before_pid=$!
failed=0
GLASS_USE_BUILD=1 "$here/benchmark-glass.sh" "$out/v2" "$here/.." 0 --dense || failed=$?
wait "$before_pid" || failed=$?
if [[ $failed != 0 ]]; then exit "$failed"; fi
"$py" "$here/compare-glass.py" "$out/v1" "$out/v2" "$out/report"
echo "$out/report/index.html"
