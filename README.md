# Shixpeer Play

A native macOS menu bar app that directs Play/Pause, Previous and Next to one selected player.

## Build and run

Requires macOS 14 or later and the Xcode 16 or later command-line toolchain. The Swift package uses only system frameworks.

```sh
./scripts/build-app.sh
open "build/Shixpeer Play.app"
```

Click the Shixpeer Play mark in the menu bar to open the mini player. Use its gear button for Settings, or right-click the mark to open the app menu. Shixpeer Play registers F18–F20 and uses the keyboard service to map media buttons to those hotkeys. Key remapping itself does not request Accessibility, Input Monitoring, or System & App Protection Override. macOS can ask for Automation the first time you control a scriptable player. If a keyboard reconnects while the app is running, reopen Settings to refresh the mapping.

Apple Music is selected initially. Use **Find Installed Players** to discover known players and add them individually, or **Add App…** to pick an application bundle. Choose which player receives the media keys. Pressing Play/Pause when that player is closed opens it and sends Play. Previous and Next act on a running player. If Music has no track available to play, Shixpeer Play shows a brief message to choose one in Music. Status messages are available even when track banners are disabled.

The menu bar icon reflects the selected player’s playback state when available. Apple Music and Spotify report changes made directly in the player. **Fade audio on play and pause** applies a short volume ramp in Apple Music and Spotify when pausing or resuming a loaded track, then restores the player’s volume.

**Show mini player on media key presses** controls automatic display. The card starts fading in immediately, updates the track title, artist, artwork and total duration as data arrives, and stays open while hovered. It stays visible when switching Spaces and dismisses on outside clicks or when another app becomes active on the same Space. Its fade animations respect Reduce Motion. The transport controls use the same commands as the media keys. Clicking the menu bar mark can open the card even when automatic display is off. When you have added multiple players, click the player name in the mini player to open a floating picker and choose which app receives media keys. The mini player and picker use translucent backgrounds that blur the windows behind them. They respect Reduce Transparency.

## Compatibility

| Target | Playback | Track banner |
| --- | --- | --- |
| Apple Music | Apple Events | Title, artist, time, artwork when exposed by Music |
| Spotify | Apple Events | Title, artist, time, artwork when available from Spotify's image CDN |
| VLC | Apple Events | Title and time from VLC's scripting dictionary |
| Safari | MediaRemote for an existing Safari Now Playing session | Unavailable |
| Other apps | Unavailable | Unavailable |

Unsupported apps can be added to the player list. Shixpeer Play shows their compatibility status in Settings and the mini player. Keyboard media buttons and Bluetooth headset controls may follow different paths. Shixpeer Play releases its mappings when the screen locks or the session becomes inactive, and reapplies them when you return to your session. While locked, macOS handles media keys. The original mappings are also restored when the app quits normally. If the app is force-quit, relaunch it and use Quit to remove its mappings. Playback on a cold launch depends on the player having media available to resume.

### Apple Music AirPlay

With Apple Music selected, use the AirPlay button in the mini player to view Music’s available outputs, select multiple speakers, and set each selected output’s volume. Shixpeer Play sends these commands to Music through Automation. Apple Music handles the audio stream and synchronization. The System Output row displays the current macOS output, including Bluetooth headphones.

### Safari

Play a video in Safari to establish a Now Playing session. Shixpeer Play sends commands only when the local session resolves to Safari. This route uses a private macOS framework and may change with macOS updates. It does not use System & App Protection Override.

## Source layout

- `App.swift` owns the lifecycle, persisted player list, status icon and settings window.
- `PlaybackController.swift` runs playback requests and updates the track banner.
- `MediaKeys.swift` manages HID mappings and registers global hotkeys.
- `Players.swift` defines the persisted player model and discovery catalog.
- `PlayerConnection.swift` sends playback commands, reads track data and fades volume.
- `MusicAirPlay.swift` contains Music’s AirPlay commands and output controls.
- `PlayerSettings.swift` and `TrackBanner.swift` implement the UI.
- `Resources/` and `scripts/build-app.sh` assemble and sign the macOS bundle.

The app waits for key events on the main run loop. Apple Events run on a serial background queue. Track data is fetched after relevant actions when the banner is enabled. There is no recurring background polling. Spotify artwork is the only outbound network request made by this app.

## Verification

Run `swift test` for the event codes, fade recovery, duration units and playback polling decisions.

### Manual checks

1. On a fresh profile, check that only Apple Music appears. Add an installed player through discovery and another through the application picker. Reopen settings and confirm the selection persists after relaunch.
2. With Apple Music closed and a resumable queue available, press the physical Play/Pause key. Confirm Music opens and starts playing once. With browser audio active, confirm a subsequent press goes only to Music.
3. Press Previous and Next and check the title, artist, artwork and time against the actual track. Confirm the card closes after about four seconds and stays hidden on pause or when disabled in Settings.
4. With no current track in Music, press Play and check for the message to choose a song.
5. Repeat on each supported macOS version and test a Bluetooth keyboard separately if relevant.

## Release outside the Mac App Store

Local builds use ad-hoc signing by default. To prepare a release, set
`SHIXPEER_CODESIGN_IDENTITY` to a Developer ID Application identity and set
`SHIXPEER_NOTARY_PROFILE` to a Keychain profile configured with
`xcrun notarytool store-credentials`.

```sh
export SHIXPEER_CODESIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export SHIXPEER_NOTARY_PROFILE='shixpeer-play'
./scripts/release.sh
```

The script verifies the signature and secure timestamp, submits the app to
Apple, staples the accepted ticket, then checks the result with Gatekeeper.
Publish the resulting `build/Shixpeer-Play-<version>.zip`. If no notary profile
is supplied, the script produces a `-signed.zip` archive for notarization.
The build uses the host architecture and targets macOS 14 or later.

The bundle icon appears in Finder and when the app is pinned to the Dock.
Shixpeer Play runs as a menu bar utility. Choose a repository license before
publishing the source code.
