//
//  TrackAttributesService.swift
//  Swiftify
//
//  The playing track's tempo and key, as Spotify's extended metadata knows them.
//

import Foundation

/// Loads and remembers each track's tempo and key.
///
/// The player bar asks once per track. An answer is kept for the session — including
/// "Spotify has none", which does not change — so revisiting a track costs no request.
@MainActor
@Observable
final class TrackAttributesService {
    private let spclient: SpclientAPI

    /// In-flight loads by track id, so two looks at the same track share one request.
    private let requests = InFlightRequests<TrackAudioAttributes?>()

    /// What each track resolved to, absent attributes included.
    private var cache: [String: TrackAudioAttributes?] = [:]
    /// The order the cache filled in, so the oldest entries go first.
    private var loaded: [String] = []

    /// How many tracks' answers are kept. Small: the bar only shows the current track.
    private static let cacheLimit = 80

    init(spclient: SpclientAPI = SpclientAPI()) {
        self.spclient = spclient
    }

    /// What is known for `trackId`, or nil while loading or when Spotify has none.
    func attributes(for trackId: String) -> TrackAudioAttributes? {
        cache[trackId] ?? nil
    }

    /// Loads the track's attributes unless they were already asked for. A track without
    /// attributes, or one Spotify refuses (401/403/404), is remembered as having none; a
    /// transport failure is not, so a later track change can ask again.
    @discardableResult
    func load(trackId: String) async -> TrackAudioAttributes? {
        guard !trackId.isEmpty else { return nil }
        if cache.keys.contains(trackId) {
            return cache[trackId] ?? nil
        }

        do {
            let attributes = try await requests.run(trackId) { [spclient] in
                try await spclient.audioAttributes(trackId: trackId)
            }
            remember(attributes, for: trackId)
            if let attributes {
                debugLog("TrackAttributesService", "\(trackId): \(attributes.displayText)")
            } else {
                debugLog("TrackAttributesService", "\(trackId): no attributes")
            }
            return attributes
        } catch SpclientError.invalidId {
            remember(nil, for: trackId)
            return nil
        } catch let SpclientError.requestFailed(status, _) where status == 401 || status == 403 || status == 404 {
            remember(nil, for: trackId)
            return nil
        } catch {
            debugLog("TrackAttributesService", "\(trackId): attributes failed — \(error)")
            return nil
        }
    }

    private func remember(_ attributes: TrackAudioAttributes?, for trackId: String) {
        if cache.index(forKey: trackId) == nil {
            loaded.append(trackId)
        }
        cache[trackId] = attributes

        while loaded.count > Self.cacheLimit, let oldest = loaded.first {
            loaded.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }
}
