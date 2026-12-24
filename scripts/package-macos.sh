#!/bin/bash
set -euo pipefail

project_dir="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_dir"

# Both launchers exercise the same library bundle. The Orders project is a
# separate SwiftPM client so it cannot silently inherit demo dependencies.
variant="${1:-demo}"
case "$variant" in
    demo)
        package="$project_dir"
        product="LoomGlassDemo"
        title="LoomGlass"
        version="0.0.2"
        build="8"
        # LoomGlass.zip contains the SwiftPM sources.
        archive_name="$title.app.zip"
        identifier="dev.loom-liquid-glass.demo"
        extra_bundle="LoomGlass_LoomGlassGallery"
        language="en"
        ;;
    orders)
        package="$project_dir/Examples/Orders"
        product="Orders"
        title="LoomGlass Orders"
        version="1.2.1"
        build="7"
        archive_name="$title.zip"
        identifier="dev.loom-liquid-glass.orders"
        extra_bundle="Orders_Orders"
        language="zh-Hans"
        ;;
    *)
        printf 'Usage: %s [demo|orders]\n' "$0" >&2
        exit 2
        ;;
esac

swift build --package-path "$package" --configuration release --product "$product"
products_dir="$(swift build --package-path "$package" --configuration release --show-bin-path)"
dist_dir="$project_dir/dist"
app_path="$dist_dir/$title.app"
archive_path="$dist_dir/$archive_name"
if [[ -d "$archive_path" ]]; then
    printf 'Cannot replace a directory at %s\n' "$archive_path" >&2
    exit 1
fi

mkdir -p "$dist_dir"
stage_dir="$(mktemp -d "$dist_dir/.package-macos.XXXXXX")"
trap 'rm -rf "$stage_dir"' EXIT

staged_app="$stage_dir/$title.app"
contents="$staged_app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
install -m 755 "$products_dir/$product" "$contents/MacOS/$product"
install -m 644 LICENSE "$contents/Resources/LoomGlass-LICENSE.txt"
install -m 644 Vendor/Loom/LICENSE "$contents/Resources/Loom-LICENSE.txt"

for bundle in LoomGlass_LoomGlass "$extra_bundle" Loom_LoomCompiler Loom_LoomUI; do
    ditto "$products_dir/$bundle.bundle" "$contents/Resources/$bundle.bundle"
done
if [[ "$variant" == "demo" ]]; then
    "$products_dir/$product" --compile-gallery "$contents/Resources/LoomGlassGallery.loomb"
fi

cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>$language</string>
    <key>CFBundleDisplayName</key>
    <string>$title</string>
    <key>CFBundleExecutable</key>
    <string>$product</string>
    <key>CFBundleIdentifier</key>
    <string>$identifier</string>
    <key>CFBundleName</key>
    <string>$title</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$version</string>
    <key>CFBundleVersion</key>
    <string>$build</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
</dict>
</plist>
PLIST

plutil -lint "$contents/Info.plist"
codesign --force --sign - "$staged_app"
codesign --verify --deep --strict "$staged_app"

# Build the archive from the exact signed bundle that will go into dist.
staged_zip="$stage_dir/package.zip"
ditto -c -k --sequesterRsrc --keepParent "$staged_app" "$staged_zip"
unzip -tq "$staged_zip" >/dev/null
unpacked_dir="$stage_dir/unpacked"
ditto -x -k "$staged_zip" "$unpacked_dir"
unpacked_app="$unpacked_dir/$title.app"
codesign --verify --deep --strict "$unpacked_app"
cmp "$contents/MacOS/$product" "$unpacked_app/Contents/MacOS/$product"
# A local SwiftPM cache must never mask a missing font, shader or screen.
unpacked_resources="$unpacked_app/Contents/Resources"
cmp LICENSE "$unpacked_resources/LoomGlass-LICENSE.txt"
cmp Vendor/Loom/LICENSE "$unpacked_resources/Loom-LICENSE.txt"
kit_resources="$unpacked_resources/LoomGlass_LoomGlass.bundle/Contents/Resources/Resources"
diff -qr -x .DS_Store -x Themes Sources/LoomGlass/Resources "$kit_resources"
client_resources="$unpacked_resources/$extra_bundle.bundle/Contents/Resources"
if [[ "$variant" == "orders" ]]; then
    cmp "$package/Sources/Orders/Orders.loom" "$client_resources/Orders.loom"
    test ! -e "$unpacked_resources/LoomGlass_LoomGlassGallery.bundle"
    test ! -e "$products_dir/LoomGlassGallery.o"
    test ! -e "$products_dir/LoomTools.o"
else
    diff -qr -x .DS_Store -x Themes Demo/Gallery/Resources "$client_resources/Resources"
fi
for shader in LoomShaderHeader.metal LoomShaders.metal; do
    test -s "$unpacked_resources/Loom_LoomUI.bundle/Contents/Resources/Shaders/$shader"
done
test -s "$unpacked_resources/Loom_LoomCompiler.bundle/Contents/Resources/Docs/language.md"
(
    cd "$unpacked_dir"
    "$unpacked_app/Contents/MacOS/$product" --check
    if [[ "$variant" == "demo" ]]; then
        "$unpacked_app/Contents/MacOS/$product" --test
    fi
)
codesign --verify --deep --strict "$unpacked_app"

if [[ -e "$app_path" ]]; then
    mv "$app_path" "$stage_dir/previous.app"
fi
if ! mv "$staged_app" "$app_path" || ! mv -f "$staged_zip" "$archive_path"; then
    if [[ -e "$app_path" ]]; then
        mv "$app_path" "$stage_dir/failed.app"
    fi
    if [[ -e "$stage_dir/previous.app" ]]; then
        mv "$stage_dir/previous.app" "$app_path"
    fi
    exit 1
fi

printf '%s\n' "$app_path"
