#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
configuration="${1:-release}"
case "$configuration" in
    debug|release) ;;
    *) printf 'Usage: %s [debug|release]\n' "$0" >&2; exit 2 ;;
esac

swift build --configuration "$configuration"
binary_dir="$(swift build --configuration "$configuration" --show-bin-path)"
mkdir -p build
staging="$(mktemp -d "$PWD/build/.staging.XXXXXX")"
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
destination="$PWD/build/Shixpeer Play.app"
rm -rf "$destination"
mv "$app" "$destination"
printf '%s\n' "$destination"
