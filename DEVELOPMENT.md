# Development Guide

How Swiftify is put together, and how to build, run and debug it.

## Architecture

Swiftify is a SwiftUI app whose one dependency outside Apple's SDKs is Sparkle, the updater,
which Xcode resolves as a Swift package. It plays audio itself: a native AVAudioEngine
pipeline decodes the FLAC, Ogg Vorbis and MP3 files that spclient serves and PlayPlay
decrypts locally, and this Mac registers on Spotify Connect as the player. Signing in, the
library, search, Connect control and Spotify DJ are all spoken in Swift too.

```
 SwiftUI views ── view models ── AppStore + services (Store/)
                                      │
   ┌──────────────────┬───────────────┴──────┬───────────────────────────┐
   │                  │                      │                           │
   Auth/              PartnerAPI/            SpotifyPlayer (facade)      DJ/
   one OAuth grant,   pathfinder GraphQL,    │                           Lexicon pages,
   loopback redirect  spclient REST and      SwiftLibrespot/             requests, TTS
                      connect-state          LibrespotClient
                      commands               ├── LibrespotSession
                                             │   ├── DealerConnection (WebSocket)
                                             │   └── SpircController (this Mac's player)
                                             └── AudioPipeline
                                                 ├── AudioFetcher ── PlayPlay/ (decrypt)
                                                 └── AVAudioEngine (FLAC/Ogg/MP3)
```

| Where | What it does |
|---|---|
| `Swiftify/Auth/` | One OAuth grant (PKCE) against Spotify's own desktop client id, redirected to a one-shot listener on a loopback port. That single token is the bearer for every HTTP API and the dealer; tokens live in the keychain. |
| `Swiftify/PartnerAPI/` | The APIs Spotify's own clients use: pathfinder GraphQL at `api-partner.spotify.com` for the library, search and pages, and spclient REST. Every play, transport command and transfer goes over spclient's connect-state (`SpclientAPI.swift`). The public Web API is not used. |
| `Swiftify/Store/` | The normalized `AppStore` and the services that fill it, and `PlayerModel`, which holds what the UI shows of the player. |
| `Swiftify/SpotifyPlayer.swift` | The static facade over `LibrespotClient.shared`: the session's lifecycle, transfers, native quality setting, and the snapshot types. The client publishes its state as snapshots, which `PlayerModel` applies on the main actor. Plays and commands do not go through it: `PlaybackViewModel` sends them over connect-state, to this Mac's device or another device. |
| `Swiftify/Updater.swift` | Sparkle's `SPUStandardUpdaterController`, the **Check for Updates…** menu item, and the Settings › Updates pane. The appcast is the one published with the app's GitHub releases; the settings let a user turn the daily check and automatic installs on or off. |
| `Swiftify/Soloist/` | Legacy Soloist engine from the earlier Soloist-only player; it is not started or shown by the native player. |
| `Swiftify/SwiftLibrespot/` | The native player and Spotify Connect controller: a Swift port of [librespot](https://github.com/librespot-org/librespot)'s protocol handling, extended with local playback, queue, handover and DJ narration. |
| `…/Core/`, `…/Public/` | `LibrespotSession` owns the dealer and Spirc for one login. `LibrespotClient` owns the queue, mirrors the cluster into `PlayerSnapshot`s, recovers the session after sleep or a lost connection, and runs local playback commands. |
| `…/Audio/` | `AudioFetcher` obtains the PlayPlay license and CDN audio, decrypts it and caches the result; `AudioPipeline` plays decrypted files through AVAudioEngine and emits position/state events. |
| `Swiftify/PlayPlay/` | Swift port of the PlayPlay v5 P-code runtime (license response → key → stream cipher) with its clean-room resources; see `PlayPlay/data/NOTICE.md`. |
| `Swiftify/DJ/` | `DJAPI` speaks Spotify DJ's Lexicon pages, playlist signals, typed requests and client-TTS narration. |
| `…/Network/` | `APResolver`, for the dealer and spclient endpoints, and `SPClient`, spclient's context resolver, which says what tracks an album or playlist queues as. |
| `…/Dealer/`, `…/Connect/` | The dealer WebSocket, which pushes the cluster and receives connect-state player commands, and `SpircController`, which registers this Mac's visible player device, reports its state and answers commands. |
| `…/Proto/` | A small hand-written protobuf reader and writer, and the messages built with it. |

## Prerequisites

- Xcode 27 or later, for the macOS 27 SDK
- macOS 27 or later
- A Spotify Premium account
- PlayPlay resources in `Swiftify/PlayPlay/data/` are bundled into the app; see `NOTICE.md`
  for their CC BY-NC-SA 4.0 provenance

## Building

Open `Swiftify.xcodeproj` and build (⌘B), or:

```bash
xcodebuild -scheme Swiftify -destination 'platform=macOS' build
```

The unit tests:

```bash
xcodebuild -scheme Swiftify -configuration Debug test -destination 'platform=macOS' -only-testing:SwiftifyTests GENERATE_INFOPLIST_FILE=YES
```

They run inside the app (`TEST_HOST`). Hosting them, it opens an empty window and does not sign
in, so a test run leaves the Debug app you have open, and its Connect device, alone.

Debug builds compile with `-O` (`SWIFT_OPTIMIZATION_LEVEL`), because the PlayPlay P-code
interpreter takes tens of seconds per track at `-Onone`; the `DEBUG` logs stay on. A freshly
rebuilt ad-hoc app can ask macOS for access to the stored Spotify grant in the Keychain —
allow it once and the app continues.

Format Swift before committing:

```bash
swiftformat --swiftversion 6.4 .
```

## Running and debugging

Debug builds log to stderr through `debugLog`, which compiles away in Release. Run the
binary directly to read it, and filter by module. The main prefixes are `SpircController`,
`DealerConnection`, `LibrespotSession`, `LibrespotClient`, `AudioPipeline`, `PlaybackViewModel`
and `DJ`:

```bash
"$(xcodebuild -scheme Swiftify -showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR /{print $3}')/Swiftify.app/Contents/MacOS/Swiftify" 2>&1 | grep -E 'AudioPipeline|SpircController|DJ'
```

Debug builds also read a few environment variables that drive playback without the UI:

| Variable | Effect |
|---|---|
| `SPOTIFLY_DEBUG_AUTOPLAY=1` | Plays a fixed album about 5 s after launch; a `spotify:` uri instead of `1` plays that, `spotify:dj` starts the DJ |
| `SPOTIFLY_DEBUG_PAUSE_AFTER=<s>` | With autoplay: pauses after that long, resumes 6 s later |
| `SPOTIFLY_DEBUG_DJ_REQUEST="<text>"` | With the DJ playing: sends a typed request 10 s after autoplay |
| `SPOTIFLY_DEBUG_OPEN_INSPECTOR=1` | Opens the right-hand Now Playing drawer after launch |
| `SPOTIFLY_DEBUG_NEXT_AFTER=<s>` | With autoplay: skips twice, that far apart |
| `SPOTIFLY_DEBUG_QUEUE_AFTER=<s>` | Queues a track, then an album |
| `SPOTIFLY_DEBUG_OPEN=<uri>` | Opens a `spotify:album:`, `spotify:artist:` or `spotify:playlist:` page, for an id nothing in the app leads to |
| `SPOTIFLY_DEBUG_DEVICE_ID=<id>` | Registers this Mac's player under another id, so a second instance is a second player |
| `SPOTIFLY_DEBUG_TRANSFER_TO=<name>` with `SPOTIFLY_DEBUG_TRANSFER_TO_AFTER=<s>` | Hands playback to the named device |
| `SPOTIFLY_DEBUG_SETTINGS=updates` | With a Settings pane's name (`updates`, `playback`, …), opens Settings on that pane 2 s after launch, for checking a pane without clicking through the sidebar |
| `SPOTIFLY_DEBUG_REINIT_AFTER=<s>` | Rebuilds the session as Speakers → Reconnect does, and logs the bar's track before and after |
| `SPOTIFLY_DEBUG_RESUME_AFTER=<s>` | Presses Play, as the bar's button does: a resume on the active device, or with none, a transfer of the last playback to this Mac |

Connect only shows its problems with a second device, such as Spotify's web player. A
second instance under `SPOTIFLY_DEBUG_DEVICE_ID` registers as a second player; only one can
be active at a time.

The desktop widget talks to the app over loopback port `47831` (`WidgetWire.port`):
`GET /state` and `GET /artwork` read what plays, `POST /playPause`, `/next` and `/previous`
press its buttons. The app also writes the last snapshot and cover into the widget's own
container so the widget can draw them when the app is closed.

Three things to know about signing in:

- **One grant per account.** Spotify keeps a single live refresh token per account and
  client id, and rotates it on every refresh. Anything else signed in with the same
  client id — Swiftify on another Mac, a probe — revokes this one's when it refreshes, and
  the app then signs out.
- **Release and development builds share their data.** The app is not sandboxed, and both
  builds have the bundle id `rvdh.Swiftify`. So they use the same folder,
  `~/Library/Application Support/Swiftify/`, and the same preferences,
  `~/Library/Preferences/rvdh.Swiftify.plist`. They also share the keychain items. A
  Developer ID build and a locally signed one have different signatures, so macOS can ask
  whether one may read the item the other wrote. The app waits until someone answers.
- **Legacy Soloist data** may remain in `~/Library/Application Support/Swiftify/Soloist/`
  from earlier versions; the native player does not start or read it.

## Performance

[`docs/cpu-benchmark.md`](docs/cpu-benchmark.md) records CPU measurements of an earlier
built-in player. Its scripts are in git history.
