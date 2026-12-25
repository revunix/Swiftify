//
//  NowPlayingProvider.swift
//  SwiftifyWidgets
//
//  Asks the app what plays, and the cover it names.
//

import Foundation
import WidgetKit

struct NowPlayingEntry: TimelineEntry, Sendable {
    let date: Date
    /// The app's answer; nil when it is not running.
    let nowPlaying: WidgetNowPlaying?
    /// The cover, already downloaded: a widget cannot load one while it draws.
    let artwork: Data?
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), nowPlaying: .placeholder, artwork: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        let completion = UncheckedSendable(value: completion)
        Task {
            completion.value(await Self.entry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        let completion = UncheckedSendable(value: completion)
        Task {
            let entry = await Self.entry()
            // A playing widget redraws often enough that the cover's position does not trail the
            // song; a paused one has nothing to show and waits for the app's own reload.
            let refresh: TimeInterval = entry.nowPlaying?.isPlaying == true ? 30 : 300
            completion.value(
                Timeline(
                    entries: [entry],
                    policy: .after(Date().addingTimeInterval(refresh)),
                ),
            )
        }
    }

    private static func entry() async -> NowPlayingEntry {
        // The app writes what it plays into this extension's container, so the widget draws the
        // last song even while the app naps or is closed.
        if let state = WidgetWire.readState() {
            return NowPlayingEntry(date: Date(), nowPlaying: state, artwork: WidgetWire.readCover())
        }

        // Nothing written yet: ask the app once.
        let state = await WidgetBridgeClient.state()
        let artwork = await ArtworkLoader.shared.artwork(for: state?.artworkURL)
        return NowPlayingEntry(date: Date(), nowPlaying: state, artwork: artwork)
    }
}

/// WidgetKit's completion handlers are not marked `Sendable`, though they are answered exactly
/// once from the task that reads the app. This carries one there.
private struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
}

/// The current cover, kept until the song changes. The bytes come from the app over the same
/// loopback port as the state, so the widget's own sandbox never reaches a picture host.
actor ArtworkLoader {
    static let shared = ArtworkLoader()

    private var cached: (url: URL, data: Data)?

    func artwork(for url: URL?) async -> Data? {
        guard let url else { return nil }
        if let cached, cached.url == url {
            return cached.data
        }
        if let data = await WidgetBridgeClient.artwork() {
            cached = (url, data)
            return data
        }
        // The app could not hand it over in time; ask the picture host directly, so one slow
        // answer does not leave the widget without a cover.
        if let (data, _) = try? await URLSession.shared.data(from: url), !data.isEmpty {
            cached = (url, data)
            return data
        }
        return nil
    }
}
