//
//  LyricsView.swift
//  Swiftify
//
//  The playing track's lyrics in the Now Playing drawer, line by line
//

import SwiftUI

/// The playing track's lyrics: the line being sung lit, the lines around it receding, and a click
/// on any line that seeks to it.
///
/// The clock is the player's own anchor, which follows whichever device plays — this Mac, or a
/// phone — so the words move with what is heard, and stop with it: `TimelineView` asks for a tick
/// four times a second while something plays and for none while it does not.
struct LyricsView: View {
    let track: Track

    @Environment(LyricsService.self) private var lyricsService
    @Environment(PlaybackViewModel.self) private var playbackViewModel

    @State private var load: Load = .loading

    private enum Load: Equatable {
        case loading
        case loaded(Lyrics?)
        case failed
    }

    var body: some View {
        Group {
            switch load {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case let .loaded(lyrics):
                if let lyrics {
                    lines(lyrics)
                } else {
                    ContentUnavailableView("lyrics.none", systemImage: "text.alignleft")
                }

            case .failed:
                ContentUnavailableView {
                    Label("lyrics.failed", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("action.try_again") {
                        Task { await loadLyrics() }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: track.id) {
            await loadLyrics()
        }
    }

    private func lines(_ lyrics: Lyrics) -> some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !playbackViewModel.isPlaying)) { _ in
            let positionMs = Int(playbackViewModel.interpolatedPositionMs)
            let active = activeIndex(in: lyrics.lines, at: positionMs)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                            lineView(line, index: index, active: active)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                // The line being sung sits in the middle of the drawer, so the one that follows
                // is where the eye already is.
                .onAppear { proxy.scrollTo(active, anchor: .center) }
                .onChange(of: active) { _, new in
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(new, anchor: .center)
                    }
                }
            }
        }
    }

    private func lineView(_ line: LyricsLine, index: Int, active: Int?) -> some View {
        let distance = active.map { abs($0 - index) }
        let isActive = distance == 0

        return Button {
            // A line begins where its stamp says, so a tap goes there and the line lights as the
            // player reports the new position.
            playbackViewModel.seek(to: UInt32(clamping: line.startMs))
        } label: {
            Text(line.text)
                .font(.system(size: 15, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .opacity(opacity(distance))
                // Beyond a couple of lines the words stop competing with the one that matters.
                .blur(radius: distance.map { $0 > 3 ? 1 : 0 } ?? 1)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(index)
        .accessibilityHint("lyrics.seek")
    }

    /// Lines read like a page: the one being sung at full strength, its neighbours fading with
    /// the distance, and everything beyond them a backdrop.
    private func opacity(_ distance: Int?) -> Double {
        switch distance {
        case 0: 1
        case 1: 0.6
        case 2: 0.45
        default: 0.3
        }
    }

    /// The last line that has started, which is the one being sung.
    private func activeIndex(in lines: [LyricsLine], at positionMs: Int) -> Int? {
        var low = 0
        var high = lines.count - 1
        var found: Int?

        while low <= high {
            let middle = (low + high) / 2
            if lines[middle].startMs <= positionMs {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }

        return found
    }

    private func loadLyrics() async {
        load = .loading
        do {
            load = .loaded(try await lyricsService.lyrics(for: track))
        } catch is CancellationError {
            // The pane closed or the track changed; the service keeps the load going.
        } catch {
            debugLog("LyricsService", "\(track.id): lyrics failed — \(error)")
            load = .failed
        }
    }
}
