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

Swiftify is an independent Spotify client for the Mac. It speaks Spotify's own partner APIs, plays on this Mac with its own native audio engine, and controls any other Connect device from the same window. There is no Web API app to register and no browser wrapper.

## Features

### Playback

- **Native playback with lossless.** Swiftify streams through spclient, licenses and decrypts PlayPlay locally, and decodes FLAC (including 24-bit), Ogg Vorbis and MP3 with Core Audio. Automatic quality picks the best format Spotify allows, up to lossless, and falls back when a format is refused.
- **Controls the whole Connect cluster.** This Mac registers as a player of its own; every device, the active one, its volume, the queue, and transfers between speakers, phones and this Mac stay in sync.
- **Spotify DJ, with requests.** Start Your DJ from Home. While it plays, the player bar shows a DJ indicator that lights up when the DJ speaks; it opens the DJ panel with the live words, Auto-skip voice, Skip speech and Let DJ pick, suggestions, and a request field. The Home card's speech-bubble button opens the same panel.
- **Native audio shaping.** A 12-band equalizer with presets, auto preamp and peak limiter, effects (Underwater, Lo-Fi, Telephone, Echo, Chorus, Reverb), and a live 16-band spectrum run on this Mac's own audio path. DJ narration stays dry.
- **Tempo and key.** Tracks with Spotify audio attributes show a small BPM/Camelot-key badge in the player bar.
- **Canvas, queue and lyrics.** The Now Playing drawer shows the track's Spotify Canvas, the whole Up Next queue, and lyrics from Spotify or LRCLIB with line/word/fill highlighting, furigana above kanji, and optional Latin romanization for Japanese, Korean and Chinese lyrics.
- **Local Files and Offline Downloads.** Play audio files from your Mac through the native player (local files stay out of Connect), and save Spotify tracks for offline playback from the track menu; a Local Files sheet manages both.
- **Song credits.** A track's info sheet opens Spotify's grouped Credits modal, with artist links.
- **Spotify play reporting.** Completed plays from this Mac are reported to Spotify's history/presence services after 30 seconds or half the track, so Recents, Last.fm and stats stay in step with the official client.

### Library and discovery

- **Home follows Spotify.** Its shelves, recently played, the featured context, and Spotify's DJ, which starts playing instead of opening a page.
- **The library in the sidebar.** Liked songs, playlists with folders and pins, albums, and artists. Playlists can be reordered by dragging, and the order is written back to Spotify's rootlist.
- **Search with suggestions.** Results grouped by songs, artists, albums and playlists, plus a Top Result and recent searches kept on this Mac.
- **A playlist page of its own.** Every playlist in the account, grouped by who made it.

### Design and details

- **Native Liquid Glass.** SwiftUI surfaces, a sidebar that carries the traffic lights, glass cards and controls, light and dark, six accent choices including Neutral, true black, and a Transparency slider that reaches every window.
- **Stats.** Top tracks, artists and albums from Spotify's own top lists, with a local chart of the weeks this Mac has listened.
- **Keyboard and media keys.** Fixed shortcuts, Space for playback, and Now Playing in Control Center.
- **Integrations.** Discord Rich Presence (bring your own Discord application ID), a Liquid Glass menu-bar mini player, global play/pause/next/previous hotkeys, launch at login, HTTP/SOCKS5 proxy settings with Keychain-stored credentials.
- **Themes.** Native Liquid Glass theme palettes, custom accent colours, and a safe `--swiftify-*` CSS custom-properties override.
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

## Signing in

1. Open Swiftify and click **Connect with Spotify**.
2. Authorize the app in the browser tab that opens.

That signs you in. You can browse, search and play on your other Spotify Connect devices straight away.

## Playing on this Mac

Swiftify plays on this Mac itself, with no player to install or key to enter. Choose a quality under **Settings → Playback**; Automatic tries lossless first and falls back as Spotify allows. The same Mac appears as **Swiftify** in your other Spotify apps' device lists, so playback can be controlled from there too.

To ask Spotify's DJ for something specific, open the DJ indicator in the player bar (or the speech-bubble button on the **Your DJ** card). The panel shows what the DJ is saying, lets you type a request or pick a suggestion, and has **Auto-skip voice** and **Skip speech** controls.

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

- PlayPlay decryption resources derive from [SpotiRip-Lossless](https://github.com/mcbabel/SpotiRip-Lossless) under CC BY-NC-SA 4.0; see `Swiftify/PlayPlay/data/NOTICE.md`.
- Spotify Connect follows the protocol work of [librespot](https://github.com/librespot-org/librespot).
- Lyrics that Spotify does not license come from [LRCLIB](https://lrclib.net).
- Swiftify is a fork of [Spotifly](https://github.com/ralph/Spotifly) by Ralph von der Heyden.
- Swiftify is an independent project, not affiliated with, endorsed by, or supported by Spotify.

## License

Swiftify is released under the MIT License. See [LICENSE](LICENSE) for details.
