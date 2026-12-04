# Shixpeer Play

English · [Українська](docs/README.uk.md) · [Polski](docs/README.pl.md)

**One set of media keys. The player you choose.**

You’re listening to music, then a browser tab plays a clip. The next time you press Play/Pause, your Mac may control that tab instead. Shixpeer Play lets you pick which app gets the keyboard’s Play/Pause, Previous and Next keys. Apple Music is selected when you first open it.

[Download for Apple Silicon](https://github.com/shiXpeer/play/releases/latest/download/Shixpeer-Play-arm64.zip) · [Download for Intel](https://github.com/shiXpeer/play/releases/latest/download/Shixpeer-Play-x86_64.zip)

macOS 14 or later. Signed and notarized. Unzip the download, move **Shixpeer Play.app** to **Applications**, and open it. Look for its icon in the menu bar.

## The player is one click away

Click the menu bar icon to see what’s playing, control playback or switch players. The optional track banner shows the title, artist, artwork and total duration when the player provides them.

![Mini player below the macOS menu bar with a demo track](docs/screenshots/mini-player.png)

## Set it up once

Open Settings from the mini player’s gear icon. Use **Find Installed Players** or **Add App…** to add an app, then select it. Pressing Play/Pause can open a supported player that’s closed and resume playback if it has something queued.

It’s a small native app that waits for key presses. It doesn’t constantly poll your players. Keyboard control needs no Accessibility, Input Monitoring or System & App Protection Override. macOS may ask for **Automation** when you first control Apple Music, Spotify or VLC.

![Settings with demo players and playback options](docs/screenshots/settings-desktop.png)

## Apple Music and AirPlay

Open AirPlay from the mini player to choose one or more Apple Music outputs and set their volumes individually. Apple Music and Spotify also support an optional short fade when you pause or resume a track.

![AirPlay with fictional speakers and individual volume controls](docs/screenshots/airplay.png)

| App | What works |
| --- | --- |
| Apple Music | Playback, track details, volume fades and AirPlay |
| Spotify | Playback, track details and volume fades |
| VLC | Playback and basic track details |
| Safari | Playback controls when Safari is already the current macOS Now Playing source |
| Other apps | Can be added to the list. Playback support is shown in Settings. |

The screenshots are demo views with fictional tracks and devices.

## From source

With Xcode 16 or newer, run `swift test` and `./scripts/build-app.sh`. Open `build/Shixpeer Play.app`. See [Release builds](docs/releasing.md) for signing and notarization.

## Website and distribution

[Play on shixpeer.com](https://shixpeer.com/globe/play/)

Anyone may use and share Play for non-commercial purposes. Commercial use and distribution are prohibited.
