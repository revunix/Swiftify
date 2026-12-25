//
//  SpotifyPlayer.swift
//  Swiftify
//
//  What the Connect session publishes, and the two calls that bind it to the account.
//
//  The snapshot types the client yields, and `SpotifyPlayer`, which starts the session with
//  the keymaster grant and forgets it at logout. Everything else goes to
//  `LibrespotClient.shared` directly. What the UI shows of the player it reads from
//  `PlayerModel`, which the client's snapshots feed. Playback commands go over connect-state
//  (`PlaybackViewModel`), to this Mac's player or another device.
//

import Foundation

/// A row of the player's queue: its track, where it comes from, and its uid. Names, artwork and
/// durations come from the store, which hydrates them by track id.
nonisolated struct QueueItem: Equatable {
    let uri: String
    /// Track provider: "context", "queue", "autoplay", or "unavailable"
    let provider: String
    /// The row's uid, which a jump to it names: the cluster's, while another device plays,
    /// and this client's own otherwise (`PlaybackQueue`). A row with none goes by its position
    /// and its track.
    var uid: String?
    /// Left out of the queue other devices show, as the delimiter this client reports between
    /// two rounds of a context; see `ProvidedTrack.isHidden`.
    var hidden = false
    /// Whether the row is the DJ talking rather than a song: the cluster marks narration rows
    /// with the context's `lexicon_set_type`.
    var isDJNarration = false
}

/// The queue around the current track, and the context it plays from.
nonisolated struct QueueState: Equatable {
    /// Empty when playback started from a bare list of tracks.
    let contextUri: String
    let currentTrack: QueueItem?
    let nextTracks: [QueueItem]
    /// What played before the current track, in play order: the most recent last.
    let previousTracks: [QueueItem]
    /// The context's own name, as the cluster gives it.
    var contextName: String?

    /// The context the queue plays from, or nil for a bare list of tracks.
    var context: String? {
        contextUri.isEmpty ? nil : contextUri
    }
}

/// Playback state as reported by the local player or a remote command.
nonisolated struct PlaybackState: Equatable {
    let isPlaying: Bool
    let isPaused: Bool
    let trackUri: String
    let positionMs: Int64
    let durationMs: Int64
    let shuffle: Bool
    let repeatTrack: Bool
    let repeatContext: Bool
    /// Timestamp (ms since epoch) when positionMs was recorded - for computing current position
    let timestampMs: Int64
    /// Whether Next goes anywhere: always for this Mac, where Next on a context's last track
    /// goes back to its first, paused; for another device, unless its `restrictions` say no.
    var canSkipNext = true
    /// Whether shuffle may be switched on: not on a station, whose context does not allow it.
    var canShuffle = true
    /// Whether repeat may be switched on from off, which a station does not allow either.
    var canRepeat = true

    init(
        isPlaying: Bool,
        isPaused: Bool = false,
        trackUri: String,
        positionMs: Int64,
        durationMs: Int64,
        shuffle: Bool,
        repeatTrack: Bool,
        repeatContext: Bool,
        timestampMs: Int64,
        canSkipNext: Bool = true,
        canShuffle: Bool = true,
        canRepeat: Bool = true,
    ) {
        self.isPlaying = isPlaying
        self.isPaused = isPaused
        self.trackUri = trackUri
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.shuffle = shuffle
        self.repeatTrack = repeatTrack
        self.repeatContext = repeatContext
        self.timestampMs = timestampMs
        self.canSkipNext = canSkipNext
        self.canShuffle = canShuffle
        self.canRepeat = canRepeat
    }
}

/// Playback that went past a track, or stopped, over an error.
///
/// Auto-advance, a remote command and a pipeline error are started by the client, not by a
/// call from the app, so their errors have no caller to be thrown to. They reach the
/// now-playing bar this way. A play the app started comes this way too, and throws the same
/// text, which `PlaybackViewModel.errorMessage` takes once.
nonisolated struct PlaybackInterruption: Equatable {
    /// What the now-playing bar says. A message about a track puts the reason before the
    /// track's name, because the bar cuts off what does not fit, and the name can go.
    let message: String
    /// Tells one interruption from the next, counted on the snapshot as `clusterRevision` is.
    /// The model passes on changes only, so without it the same track skipped twice in a row
    /// would be told once.
    let sequence: Int
}

/// Connection state of the streaming session.
nonisolated struct LibrespotConnectionState: Equatable {
    let sessionConnected: Bool
    let deviceId: String?
    let deviceName: String
    let reconnectAttempt: UInt32
    let lastError: String?
    let connectedSinceMs: UInt64?
    /// Whether this Mac may play for the account.
    let streams: Bool

    init(
        sessionConnected: Bool,
        deviceId: String?,
        deviceName: String,
        reconnectAttempt: UInt32 = 0,
        lastError: String?,
        connectedSinceMs: UInt64?,
        streams: Bool = true,
    ) {
        self.sessionConnected = sessionConnected
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.reconnectAttempt = reconnectAttempt
        self.lastError = lastError
        self.connectedSinceMs = connectedSinceMs
        self.streams = streams
    }
}

/// Everything the player tells the app, as of one moment.
///
/// The client yields one on every change, to the one consumer that shows them:
/// `PlayerModel`. The client's synchronous reads use the latest one.
nonisolated struct PlayerSnapshot: Equatable {
    var connection: LibrespotConnectionState?
    /// The Connect devices; nil until the first cluster has arrived.
    var devices: [Device]?
    /// Empty while no device is active.
    var activeDeviceId = ""
    /// Counts the cluster reports, so the model can let a fresh one overrule a
    /// transfer's guess even when it names the device it named before.
    var clusterRevision = 0
    /// Whichever device is playing: this one, or another one, mirrored.
    var playback: PlaybackState?
    var queue: QueueState?
    /// The tracks playback found Spotify withholds this login, which no list had said.
    var withheld: Set<String> = []
    /// The logical Connect volume, 0–1; nil until one has been set.
    var volume: Double?
    /// The latest interruption. It stays until the next one, so a consumer that falls behind
    /// and gets a later snapshot still sees it.
    var interruption: PlaybackInterruption?
    /// What the DJ is saying while a spoken segment plays, or nil for a song.
    var djCaption: String?
}

enum SpotifyPlayer {
    /// Initializes the session that controls playback: the dealer socket and the Spirc
    /// registration of this Mac's player.
    ///
    /// Every connect goes through here, from `PlaybackViewModel`'s lifecycle, and the client is
    /// told where its credentials come from: the keymaster grant, with the client token
    /// spclient requires.
    static func initialize() async throws {
        try await LibrespotClient.shared.initialize(credentials: .live)
    }

    /// Removes the credentials so neither a recovery nor the next launch can connect the
    /// account that just logged out: the session's, and the keymaster tokens in the keychain,
    /// a long-lived refresh token for the signed-out account if left behind.
    static func clearCredentials() async {
        await LibrespotClient.shared.clearCredentials()
        await KeymasterSession.shared.clear()
    }

    /// The streaming bitrate setting for the native player. Lossless and very high come from
    /// `AudioQuality`; this legacy stored value still names the older three tiers.
    enum Bitrate: UInt8, CaseIterable, Identifiable {
        case low = 0
        case normal = 1
        case high = 2

        var id: UInt8 { rawValue }
    }

    nonisolated static var bitrate: Bitrate {
        Bitrate(rawValue: UInt8(UserDefaults.standard.object(forKey: "streamingBitrate") as? Int ?? 1)) ?? .normal
    }

    nonisolated static var gapless: Bool {
        UserDefaults.standard.object(forKey: "gaplessPlayback") as? Bool ?? true
    }

    /// The quality the native player streams at, defaulting to Automatic. Stored locally, unlike
    /// Soloist's quality which Spotify kept for its device.
    nonisolated static var nativeAudioQuality: AudioQuality {
        guard let raw = UserDefaults.standard.object(forKey: "nativeAudioQuality") as? Int,
              let quality = AudioQuality(rawValue: raw)
        else { return .automatic }
        return quality
    }

    /// Stores the quality for the next track and applies it to the running pipeline.
    static func setNativeAudioQuality(_ quality: AudioQuality) {
        UserDefaults.standard.set(quality.rawValue, forKey: "nativeAudioQuality")
        Task { await LibrespotClient.shared.applyPlaybackSettings() }
    }
}
