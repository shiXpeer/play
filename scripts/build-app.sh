#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
configuration="${1:-release}"
case "$configuration" in
    debug|release) ;;
    *) printf 'Usage: %s [debug|release] [arm64|x86_64]\n' "$0" >&2; exit 2 ;;
esac

architecture="${2:-}"
build_dir="$PWD/build"
build_args=(--configuration "$configuration")
case "$architecture" in
    "") ;;
    arm64|x86_64)
        build_args+=(--triple "$architecture-apple-macosx14.0" --scratch-path "$PWD/.build/$architecture")
        build_dir="$build_dir/$architecture"
        ;;
    *) printf 'Architecture must be arm64 or x86_64.\n' >&2; exit 2 ;;
esac
swift build "${build_args[@]}"
binary_dir="$(swift build "${build_args[@]}" --show-bin-path)"
if [[ -n "$architecture" && "$(lipo -archs "$binary_dir/ShixpeerPlay")" != "$architecture" ]]; then
    printf 'Built executable does not match the requested architecture: %s\n' "$architecture" >&2
    exit 1
fi
mkdir -p "$build_dir"
staging="$(mktemp -d "$build_dir/.staging.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Shixpeer Play.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary_dir/ShixpeerPlay" "$app/Contents/MacOS/ShixpeerPlay"
cp Resources/Info.plist "$app/Contents/Info.plist"

iconset="$staging/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    pixels_2x=$((size * 2))
    sips -z "$size" "$size" Resources/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$pixels_2x" "$pixels_2x" Resources/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$app/Contents/Resources/AppIcon.icns" "$iconset"

identity="${SHIXPEER_CODESIGN_IDENTITY:--}"
if [[ "$identity" == "-" ]]; then
    codesign --force --sign - --entitlements Resources/Entitlements.plist "$app"
else
    codesign --force --sign "$identity" --options runtime \
        --timestamp --entitlements Resources/Entitlements.plist "$app"
fi
codesign --verify --strict "$app"
destination="$build_dir/Shixpeer Play.app"
rm -rf "$destination"
mv "$app" "$destination"
printf '%s\n' "$destination"
