//
//  MenuBarPlayerView.swift
//  Swiftify
//
//  The menu bar's mini player: cover, track, transport, progress and the device it plays on.
//

import AppKit
import SwiftUI

/// The panel shown from the menu bar's note: compact enough to read at a glance while another
/// app is in front, and inert, rather than failing, while nothing plays or nobody is signed in.
struct MenuBarPlayerView: View {
    @Environment(PlaybackViewModel.self) private var playback
    @Environment(PlayerModel.self) private var player
    @AppStorage("nativeAudioQuality") private var nativeQualityRaw = AudioQuality.automatic.rawValue

    private static let width: CGFloat = 300
    private static let artSize: CGFloat = 52

    private var currentTrack: Track? {
        playback.currentTrack
    }

    private var hasTrack: Bool {
        playback.currentTrackUri != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            trackHeader
            progress
            footer
        }
        .padding(14)
        .frame(width: Self.width)
        .background { WindowGlassBackground() }
    }

    // MARK: - Track

    private var trackHeader: some View {
        HStack(spacing: 11) {
            artwork

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: trackTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let artist = currentTrack?.artistName, !artist.isEmpty {
                    Text(verbatim: artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var trackTitle: String {
        if let track = currentTrack {
            return track.name
        }
        return String(localized: "menu_bar.not_playing")
    }

    @ViewBuilder
    private var artwork: some View {
        if let track = currentTrack {
            Artwork(
                images: track.images,
                size: Self.artSize,
                shape: AnyShape(.rect(cornerRadius: 8, style: .continuous)),
                symbol: "music.note",
                symbolFont: .title3,
                placeholderWhileLoading: true,
            )
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary)
                .frame(width: Self.artSize, height: Self.artSize)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
        }
    }

    // MARK: - Progress

    private var progress: some View {
        TimelineView(.animation(minimumInterval: 1.0, paused: !playback.isPlaying)) { _ in
            let positionMs = hasTrack ? playback.interpolatedPositionMs : 0
            let durationMs = hasTrack ? (playback.displayedDurationMs ?? 0) : 0
            let position = formatTrackTime(milliseconds: Int(positionMs))
            let duration = formatTrackTime(milliseconds: Int(durationMs))

            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { Double(positionMs) },
                        set: { playback.seek(to: UInt32($0)) },
                    ),
                    in: 0 ... Double(max(durationMs, 1)),
                )
                .controlSize(.mini)
                .disabled(!hasTrack || durationMs == 0)
                .accessibilityLabel("now_playing.position")
                .accessibilityValue(Text("now_playing.position_value \(position) \(duration)"))

                HStack {
                    Text(verbatim: position)
                    Spacer(minLength: 0)
                    Text(verbatim: duration)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
    }

    // MARK: - Controls

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                transportButton("backward.fill", label: "menu.previous_track") {
                    playback.previous()
                }
                .disabled(!hasTrack)

                transportButton(
                    playback.isPlaying ? "pause.fill" : "play.fill",
                    label: "menu.play_pause",
                ) {
                    if playback.isPlaying {
                        playback.pause()
                    } else {
                        playback.resume()
                    }
                }
                .disabled(!hasTrack)

                transportButton("forward.fill", label: "menu.next_track") {
                    playback.next()
                }
                .disabled(!hasTrack || !playback.canSkipNext)
            }

            if let device = player.activeDevice?.name, !device.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 10))
                    Text(verbatim: device)
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(.secondary)
                .help("now_playing.playing_on")
                .accessibilityLabel("now_playing.playing_on")
            }

            if player.isPlayingHere, let quality = AudioQuality(rawValue: nativeQualityRaw) {
                Text(quality.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button {
                openMainWindow()
            } label: {
                Image(systemName: "macwindow")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .help("menu_bar.open_swiftify")
            .accessibilityLabel("menu_bar.open_swiftify")
        }
        .buttonStyle(.plain)
    }

    private func transportButton(
        _ symbol: String,
        label: LocalizedStringKey,
        action: @escaping () -> Void,
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(label)
        .accessibilityLabel(Text(label))
    }

    /// Brings the main window forward, or asks the app for a new one if the window was closed.
    private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        let titledWindows = NSApp.windows.filter {
            $0.styleMask.contains(.titled) && !($0 is NSPanel)
        }
        if let window = titledWindows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Swiftify" })
            ?? titledWindows.first(where: { $0.frame.width >= 900 })
            ?? titledWindows.first
        {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            return
        }
        for action in ["newWindow:", "newWindowForTab:"] {
            if NSApp.sendAction(Selector((action)), to: nil, from: nil) {
                return
            }
        }
    }
}
