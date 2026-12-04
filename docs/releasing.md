# Release builds

Local builds use ad-hoc signing. For distribution, use a Developer ID Application identity and store your Apple notarization credentials in Keychain with `xcrun notarytool store-credentials`.

```sh
export SHIXPEER_CODESIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export SHIXPEER_NOTARY_PROFILE='shixpeer-play'
./scripts/release.sh arm64
./scripts/release.sh x86_64
```

The versioned ZIPs in `build/` contain the signed, stapled app. Publish them as `Shixpeer-Play-arm64.zip` and `Shixpeer-Play-x86_64.zip` so the latest-release links stay stable. The builds target macOS 14 or later.

Before releasing, run `swift test`. On each supported architecture, check the physical media keys, the mini player, player switching and Apple Music AirPlay. Check Bluetooth controls separately if available.
