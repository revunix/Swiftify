# Contributing to Swiftify

## Setup

Clone this repository and open `Swiftify.xcodeproj`. That is all: there is nothing to
check out beside it and nothing to build first. The app is Swift throughout. Native
playback, lossless decryption and Spotify DJ live in `Swiftify/SwiftLibrespot/Audio/`,
`Swiftify/PlayPlay/` and `Swiftify/DJ/`; `Swiftify/SwiftLibrespot/` also holds the Spotify
Connect controller.

[DEVELOPMENT.md](DEVELOPMENT.md) covers building, testing, debugging and the app's architecture.

## Before sending a change

- Build, and run the unit tests (`-only-testing:SwiftifyTests`; see DEVELOPMENT.md).
- Format with `swiftformat --swiftversion 6.4 .`
- Add a line to `CHANGELOG.md` under `[Unreleased]`.
- For anything touching playback or Spotify Connect, run the app. Connect can be broken
  while music still plays, and a second device (another instance, or Spotify's web
  player) is what shows it.

## Contributors

- [@vitbashy](https://github.com/vitbashy) — context-aware track playback (#15)
