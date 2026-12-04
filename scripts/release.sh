#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
identity="${SHIXPEER_CODESIGN_IDENTITY:-}"
if [[ -z "$identity" || "$identity" == "-" ]]; then
    printf 'Set SHIXPEER_CODESIGN_IDENTITY to a Developer ID Application identity.\n' >&2
    exit 2
fi

app="$(./scripts/build-app.sh release "${1:-}" | tail -n 1)"
signature="$(codesign -d --verbose=4 "$app" 2>&1)"
if ! grep -q '^Authority=Developer ID Application:' <<< "$signature" ||
   ! grep -q 'flags=.*runtime' <<< "$signature" ||
   ! grep -q '^Timestamp=' <<< "$signature"; then
    printf 'Expected a Developer ID Application signature with Hardened Runtime and a secure timestamp.\n' >&2
    exit 1
fi

version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
arch="$(lipo -archs "$app/Contents/MacOS/ShixpeerPlay")"
archive_base="$PWD/build/Shixpeer-Play-$version-$arch"
signed_archive="$archive_base-signed.zip"
rm -f "$signed_archive"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" "$signed_archive"

profile="${SHIXPEER_NOTARY_PROFILE:-}"
if [[ -z "$profile" ]]; then
    printf 'Signed archive awaiting notarization: %s\n' "$signed_archive"
    exit 0
fi

result="$archive_base-notary.json"
xcrun notarytool submit "$signed_archive" --keychain-profile "$profile" --wait --output-format json > "$result"
status="$(plutil -extract status raw -o - "$result")"
if [[ "$status" != Accepted ]]; then
    submission="$(plutil -extract id raw -o - "$result")"
    xcrun notarytool log "$submission" --keychain-profile "$profile" "$archive_base-notary-log.json"
    printf 'Apple notarization returned %s. See %s-notary-log.json\n' "$status" "$archive_base" >&2
    exit 1
fi

xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --strict "$app"
spctl --assess --type execute --verbose=2 "$app"

archive="$archive_base.zip"
rm -f "$archive"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" "$archive"
printf 'Notarized archive: %s\n' "$archive"
