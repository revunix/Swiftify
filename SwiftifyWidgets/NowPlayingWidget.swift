//
//  NowPlayingWidget.swift
//  SwiftifyWidgets
//
//  The cover, the song, and the three buttons under it — in the three desktop sizes.
//

import AppIntents
import AppKit
import SwiftUI
import WidgetKit

struct NowPlayingWidget: Widget {
    static let kind = "SwiftifyNowPlaying"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("widget.title")
        .description("widget.description")
        // The cover is the widget, not decoration: in the dimmed (vibrant) appearance macOS
        // removes or tints a removable background, which is what left a flat white card.
        .containerBackgroundRemovable(false)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        // The small size is the cover itself, edge to edge; the other two pad themselves.
        .contentMarginsDisabled()
    }
}

private struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry

    @Environment(\.widgetFamily) private var family

    private var nowPlaying: WidgetNowPlaying? { entry.nowPlaying }
    private var isOffline: Bool { entry.nowPlaying == nil }
    private var hasSong: Bool {
        guard let nowPlaying else { return false }
        return !nowPlaying.isEmpty
    }

    private var isPlaying: Bool { nowPlaying?.isPlaying == true }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                small
            case .systemLarge, .systemExtraLarge:
                large
            default:
                medium
            }
        }
        // The background is the system's own area, not a view that fills a proposal: a widget's
        // archived snapshot has no size to propose, and the cover drawn as content collapsed
        // there, leaving white text on a white card until a drag redrew it live.
        .containerBackground(for: .widget) {
            WidgetBackground(entry: entry, family: family)
        }
        // A click anywhere but the buttons opens the app, which is the only way to reach the
        // full player from the desktop.
        .widgetURL(URL(string: "de.rvdh.swiftify://")!)
    }

    // MARK: - Sizes

    private var small: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)

            if hasSong {
                Text(nowPlaying?.title ?? "")
                    .font(.headline)
                    .lineLimit(1)
                controls(iconSize: 13, spacing: 20)
            } else {
                Text(isOffline ? "widget.open" : "widget.nothing_playing")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private var medium: some View {
        HStack(spacing: 12) {
            cover(side: 84)

            VStack(alignment: .leading, spacing: 3) {
                if hasSong {
                    Text(nowPlaying?.title ?? "")
                        .font(.headline)
                        .lineLimit(1)
                    Text(nowPlaying?.artist ?? "")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(isOffline ? "widget.open" : "widget.nothing_playing")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 2)

                if hasSong {
                    controls(iconSize: 15, spacing: 22)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private var large: some View {
        VStack(spacing: 10) {
            cover(side: 150)

            VStack(spacing: 2) {
                if hasSong {
                    Text(nowPlaying?.title ?? "")
                        .font(.title3)
                        .fontWeight(.bold)
                        .lineLimit(1)
                    Text(nowPlaying?.artist ?? "")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let album = nowPlaying?.album, !album.isEmpty {
                        Text(album)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                } else {
                    Text(isOffline ? "widget.open" : "widget.nothing_playing")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            if hasSong, let duration = nowPlaying?.durationMs, duration > 0 {
                progress(duration: duration)
            }

            if hasSong {
                controls(iconSize: 20, spacing: 34)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
    }

    // MARK: - Pieces

    private func cover(side: CGFloat) -> some View {
        Group {
            if let data = entry.artwork, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .widgetAccentedRenderingMode(.fullColor)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "music.note")
                        .font(.system(size: side * 0.3))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
    }

    private func controls(iconSize: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Button(intent: PreviousTrackIntent()) {
                Image(systemName: "backward.fill")
                    .font(.system(size: iconSize))
            }
            .accessibilityLabel(Text("widget.previous"))

            Button(intent: PlayPauseIntent()) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: iconSize * 1.35))
            }
            .accessibilityLabel(
                Text(LocalizedStringKey(isPlaying ? "widget.pause" : "widget.play")),
            )

            Button(intent: NextTrackIntent()) {
                Image(systemName: "forward.fill")
                    .font(.system(size: iconSize))
            }
            .accessibilityLabel(Text("widget.next"))
        }
        .buttonStyle(.plain)
    }

    private func progress(duration: Int) -> some View {
        let base = nowPlaying?.positionMs ?? 0
        // The app answered when this entry was built; a playing song has moved on since.
        let elapsed = isPlaying ? Int(Date().timeIntervalSince(entry.date) * 1000) : 0
        let position = min(max(base + elapsed, 0), duration)

        return VStack(spacing: 4) {
            ProgressView(value: Double(position), total: Double(duration))
                .tint(.primary)
            HStack {
                Text(verbatim: Self.time(position))
                Spacer(minLength: 0)
                Text(verbatim: Self.time(duration))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private static func time(_ milliseconds: Int) -> String {
        let seconds = max(milliseconds, 0) / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// What the widget draws under its content. The small size is the cover, edge to edge, with the
/// scrim that keeps white text readable on a bright cover; the other sizes keep the window's
/// surface behind their rows.
///
/// It is the container background because the system sizes that itself, whatever the snapshot's
/// layout pass proposes.
private struct WidgetBackground: View {
    let entry: NowPlayingEntry
    let family: WidgetFamily

    var body: some View {
        if family == .systemSmall {
            ZStack {
                cover
                LinearGradient(
                    colors: [.black.opacity(0), .black.opacity(0.62)],
                    startPoint: .center,
                    endPoint: .bottom,
                )
            }
        } else {
            LinearGradient(
                colors: [
                    Color(nsColor: .windowBackgroundColor),
                    Color(nsColor: .underPageBackgroundColor),
                ],
                startPoint: .top,
                endPoint: .bottom,
            )
        }
    }

    @ViewBuilder
    private var cover: some View {
        if let data = entry.artwork, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                // Album artwork is the documented exception to the dimmed (accented) tinting:
                // without this macOS paints the cover a single white and the widget reads blank.
                .widgetAccentedRenderingMode(.fullColor)
                .aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(
                colors: [Color(nsColor: .darkGray), .black],
                startPoint: .top,
                endPoint: .bottom,
            )
            Image(systemName: "music.note")
                .font(.system(size: 40))
                .foregroundStyle(.white.opacity(0.45))
        }
    }
}

#Preview(as: .systemMedium) {
    NowPlayingWidget()
} timeline: {
    NowPlayingEntry(date: Date(), nowPlaying: .placeholder, artwork: nil)
}
