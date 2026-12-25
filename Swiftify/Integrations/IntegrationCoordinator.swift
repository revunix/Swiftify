//
//  IntegrationCoordinator.swift
//  Swiftify
//
//  Starts and stops the system integrations, and polls playback on the main actor for Discord.
//

import Foundation

/// Owns the hotkey registrations and the Discord connection. `start()` runs from the app
/// delegate, after the app has finished launching and never while hosting the unit tests;
/// `stop()` releases the shortcuts and closes Discord's socket.
@MainActor
final class IntegrationCoordinator {
    static let shared = IntegrationCoordinator()

    private let presence = DiscordPresence()
    private let hotkeys = GlobalHotkeys()

    private var pollTask: Task<Void, Never>?
    private var isRunning = false
    private var lastClientID: String?

    private var lastSignature: PlaybackSignature?
    private var cachedActivity: DiscordActivity?
    private var lastPositionSample: PositionSample?

    private struct PlaybackSignature: Equatable {
        let uri: String
        let title: String
        let artist: String
        let isPlaying: Bool
        let durationMs: UInt32
    }

    private struct PositionSample {
        let positionMs: Double
        let at: TimeInterval
        let isPlaying: Bool
    }

    private init() {}

    /// Registers the global hotkeys and starts the one-second playback poll. Idempotent, and
    /// skipped in the unit-test host, which must not register system shortcuts or connect to the
    /// developer's Discord.
    func start() {
        guard !isRunning, !SwiftifyApp.hostsUnitTests else { return }
        isRunning = true

        hotkeys.onAction = { action in
            let playback = PlaybackViewModel.shared
            switch action {
            case .playPause:
                if playback.isPlaying {
                    playback.pause()
                } else {
                    playback.resume()
                }
            case .next:
                playback.next()
            case .previous:
                playback.previous()
            }
        }
        hotkeys.register()

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
            }
        }
        debugLog("IntegrationCoordinator", "System integrations started")
    }

    /// Unregisters the hotkeys, cancels the poll and closes the Discord connection. Idempotent.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        pollTask?.cancel()
        pollTask = nil
        hotkeys.unregister()
        hotkeys.onAction = nil
        Task { [presence] in
            await presence.stop()
        }
        lastClientID = nil
        lastSignature = nil
        cachedActivity = nil
        lastPositionSample = nil
        debugLog("IntegrationCoordinator", "System integrations stopped")
    }

    // MARK: - Polling

    private func poll() async {
        let defaults = UserDefaults.standard
        let clientID = defaults.string(forKey: DiscordPresence.appIDKey) ?? ""
        if clientID != lastClientID {
            lastClientID = clientID
            lastSignature = nil
            cachedActivity = nil
            lastPositionSample = nil
        }
        let activity = currentActivity()
        await presence.tick(clientID: clientID, activity: activity)
    }

    /// What Discord should show right now, reusing the previous timestamps unless the track,
    /// play state, length or seek moved them. Nil clears the presence when nothing plays.
    private func currentActivity() -> DiscordActivity? {
        let playback = PlaybackViewModel.shared
        guard let uri = playback.currentTrackUri, let track = playback.currentTrack else {
            lastSignature = nil
            cachedActivity = nil
            lastPositionSample = nil
            return nil
        }

        let isPlaying = playback.isPlaying
        let storedDuration = UInt32(clamping: max(0, track.durationMs))
        let durationMs = playback.displayedDurationMs ?? storedDuration
        let positionMs = playback.interpolatedPositionMs
        let signature = PlaybackSignature(
            uri: uri,
            title: track.name,
            artist: track.artistName,
            isPlaying: isPlaying,
            durationMs: durationMs,
        )

        let now = Date().timeIntervalSince1970
        let sample = PositionSample(positionMs: Double(positionMs), at: now, isPlaying: isPlaying)
        let didSeek: Bool
        if let last = lastPositionSample, last.isPlaying == isPlaying {
            let elapsed = max(0, now - last.at)
            let expected = last.positionMs + (isPlaying ? elapsed * 1000 : 0)
            didSeek = abs(Double(positionMs) - expected) > 3000
        } else {
            didSeek = lastPositionSample != nil
        }

        if signature == lastSignature, let cached = cachedActivity, !didSeek {
            lastPositionSample = sample
            return cached
        }

        let start = Int(now - Double(positionMs) / 1000)
        var end: Int?
        if isPlaying, durationMs > positionMs {
            let durationSeconds = Int(durationMs / 1000)
            if durationSeconds > 0 {
                let candidate = start + durationSeconds
                if candidate > start {
                    end = candidate
                }
            }
        }

        let activity = DiscordActivity(
            details: track.name,
            state: track.artistName,
            startTimestamp: isPlaying ? start : nil,
            endTimestamp: isPlaying ? end : nil,
            largeImage: Self.coverURL(for: track),
        )
        lastSignature = signature
        cachedActivity = activity
        lastPositionSample = sample
        return activity
    }

    /// Discord accepts the Spotify CDN's cover URLs for Rich Presence; anything else is left out
    /// rather than turning local or private links into public ones.
    private static func coverURL(for track: Track) -> String? {
        guard let url = track.images.url(for: 512)?.absoluteString else { return nil }
        let prefix = "https://i.scdn.co/image/"
        guard url.hasPrefix(prefix) else { return nil }
        let id = url.dropFirst(prefix.count)
        guard !id.isEmpty, id.count <= 128, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return nil
        }
        return url
    }
}
