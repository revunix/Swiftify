<p align="center">
  <img src="images/icon.png" width="120" alt="Swiftify app icon">
</p>

<h1 align="center">Swiftify</h1>

<p align="center">
  <strong>A native Spotify client for macOS.</strong><br>
  Your library, your queue, and every Spotify Connect device in one SwiftUI window.
</p>

<p align="center">
  <a href="https://github.com/revunix/Swiftify/releases">Download</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="https://github.com/revunix/Swiftify/issues">Issues</a> ·
  <a href="DEVELOPMENT.md">Development</a>
</p>

![Swiftify's Home](images/screenshot-home.png)

Swiftify is an independent Spotify client for the Mac. It speaks Spotify's own partner APIs, plays on this Mac through Spotify's Soloist, and controls any other Connect device from the same window. There is no Web API app to register and no browser wrapper.

## Features

### Playback

- **Plays on this Mac through Soloist.** Swiftify downloads Spotify's own player, verifies Spotify's signature, and runs it as a child process. Spotify keeps the streaming quality for the device, so it can play up to lossless.
- **Controls the whole Connect cluster.** Every device, the active one, its volume, the queue, and transfers between speakers, phones and this Mac.
- **Spotify's sound settings.** Volume normalization and the six-band equalizer are the per-device settings Spotify's mobile app edits, and they apply from the next track.
- **Canvas, queue and lyrics.** The Now Playing drawer shows the track's Spotify Canvas, the whole Up Next queue, and line-timed lyrics from Spotify or LRCLIB.

### Library and discovery

- **Home follows Spotify.** Its shelves, recently played, the featured context, and Spotify's DJ, which starts playing instead of opening a page.
- **The library in the sidebar.** Liked songs, playlists with folders and pins, albums, and artists. Playlists can be reordered by dragging, and the order is written back to Spotify's rootlist.
- **Search with suggestions.** Results grouped by songs, artists, albums and playlists, plus a Top Result and recent searches kept on this Mac.
- **A playlist page of its own.** Every playlist in the account, grouped by who made it.

### Design and details

- **Native Liquid Glass.** SwiftUI surfaces, a sidebar that carries the traffic lights, glass cards and controls, light and dark, six accent choices including Neutral, true black, and a Transparency slider that reaches every window.
- **Stats.** Top tracks, artists, albums and genres from [stats.fm](https://stats.fm), with a local chart of the weeks this Mac has listened.
- **Keyboard and media keys.** Fixed shortcuts, Space for playback, and Now Playing in Control Center.
- **Private by construction.** One OAuth grant, tokens in the Keychain, and no Spotify Web API application to set up.

## Screenshots

| Stats | Now Playing |
| :---: | :---: |
| ![Stats](images/screenshot-stats.png) | ![Now Playing](images/screenshot-now-playing.png) |
| **Settings** | **Playing On** |
| ![Settings](images/screenshot-settings.png) | ![Playing On](images/screenshot-devices.png) |

## Installation

### Direct download

1. Download the latest build from [Releases](https://github.com/revunix/Swiftify/releases).
2. Unzip it and move `Swiftify.app` to your Applications folder.
3. Open Swiftify. macOS may ask you to confirm the first launch.

### Build from source

```bash
git clone https://github.com/revunix/Swiftify.git
cd Swiftify
open Swiftify.xcodeproj
```

Build with Xcode 27 or later. See [Development](#development) for the command-line build.

## Requirements

- macOS 27 or later
- A Spotify Premium account
- A Soloist key from Spotify's Soloist dashboard, to play on this Mac

## Signing in

1. Open Swiftify and click **Connect with Spotify**.
2. Authorize the app in the browser tab that opens.

That signs you in. You can browse, search and play on your other Spotify Connect devices straight away.

## Playing on this Mac

Swiftify plays through Soloist, Spotify's own player. Set it up once:

1. Open **Settings → Playback**.
2. Click **Get a Key from Spotify**, and create a key on Spotify's Soloist dashboard.
3. Paste the key and click **Download and Use**.
4. In the Spotify app on your phone, choose **Swiftify** once under devices.

Without Soloist, Swiftify still controls your phone, speakers and other Connect devices.

## Keyboard shortcuts

### Playback

| Shortcut | Action |
|---|---|
| Space | Play / Pause |
| ⌘ → | Next track |
| ⌘ ← | Previous track |
| ⌘ ↑ | Volume up |
| ⌘ ↓ | Volume down |
| ⌘ L | Like / Unlike the current track |

### Navigation and window

| Shortcut | Action |
|---|---|
| ⌘ F | Search |
| ⌘ 1 | Favorites |
| ⌘ 2 | Playlists |
| ⌘ 3 | Albums |
| ⌘ [ | Back |
| ⌘ ] | Forward |
| ⌘ R | Refresh the current page |
| ⌃ ⌘ S | Show / Hide the sidebar |
| ⌥ ⌘ I | Now Playing drawer |
| ⌥ ⌘ L | Lyrics |
| ⌥ ⌘ M | Mini player |
| ⌘ , | Settings |

## Development

Swiftify is a SwiftUI app for macOS 27, written in Swift 6 with strict concurrency. It has no dependencies outside Apple's SDKs. [DEVELOPMENT.md](DEVELOPMENT.md) describes the architecture, the Spotify APIs it speaks, and how to run and debug it.

```bash
xcodebuild -scheme Swiftify -destination 'platform=macOS' build
xcodebuild -scheme Swiftify -configuration Debug test -destination 'platform=macOS' -only-testing:SwiftifyTests GENERATE_INFOPLIST_FILE=YES
swiftformat --swiftversion 6.4 .
```

## Acknowledgements

- Playback on this Mac is Spotify's [Soloist](https://developer.spotify.com/dashboard/soloist), which Swiftify downloads and runs.
- Spotify Connect follows the protocol work of [librespot](https://github.com/librespot-org/librespot).
- Stats come from [stats.fm](https://stats.fm); lyrics that Spotify does not license come from [LRCLIB](https://lrclib.net).
- Swiftify is a fork of [Spotifly](https://github.com/ralph/Spotifly) by Ralph von der Heyden.
- Swiftify is an independent project, not affiliated with, endorsed by, or supported by Spotify.

## License

Swiftify is released under the MIT License. See [LICENSE](LICENSE) for details.
