//
//  PlayEventTracker.swift
//  Swiftify
//
//  Turns local playback snapshots into completed-play reports, using rustify's thresholds.
//

import Foundation

/// The bits of the local player a report needs. `serial` changes when the same track starts again
/// (repeat-one or a reconnect), so a replay is reported separately from the play before it.
nonisolated struct PlayObservation: Equatable, Sendable {
    let trackURI: String?
    let contextURI: String
    let contextIndex: UInt32
    let shuffle: Bool
    let durationMs: UInt64
    let isPlaying: Bool
    let isLoading: Bool
    let serial: UInt64
}

/// Reports a play once its tracked time is at least 30 s or half its length, and only after the
/// player stopped playing it. Observations are cheap; the caller supplies monotonic and wall
/// clocks in milliseconds so tests can drive time directly.
nonisolated struct PlayEventTracker: Sendable {
    private struct Playing: Sendable {
        var trackURI: String
        var contextURI: String
        var serial: UInt64
        var contextIndex: UInt32
        var shuffle: Bool
        var listenedMs: UInt64
        var durationMs: UInt64
        var lastTickMs: UInt64
        var wasPlaying: Bool
    }

    private var current: Playing?

    mutating func observe(_ observation: PlayObservation, monotonicMs: UInt64, wallMs: UInt64) -> PlayReport? {
        let uri = observation.trackURI
        let valid = uri.map(PlayEventWire.reportable) ?? false
        let context: String
        if observation.contextURI.hasPrefix("spotify:"), !observation.contextURI.hasPrefix("spotify:local") {
            context = observation.contextURI
        } else {
            context = uri ?? ""
        }
        let same = valid && current.map { cur in
            cur.trackURI == uri
                && cur.serial == observation.serial
                && cur.contextIndex == observation.contextIndex
                && cur.contextURI == context
        } ?? false
        let playing = observation.isPlaying && !observation.isLoading
        var report: PlayReport?

        if var cur = current {
            let elapsed = monotonicMs >= cur.lastTickMs ? monotonicMs - cur.lastTickMs : 0
            if cur.wasPlaying {
                cur.listenedMs = cur.listenedMs.addingReportingOverflow(elapsed).partialValue
            }
            if same {
                cur.durationMs = observation.durationMs
                cur.shuffle = observation.shuffle
                cur.lastTickMs = monotonicMs
                cur.wasPlaying = playing
                current = cur
                return nil
            }
            if PlayEventWire.shouldReport(listenedMs: cur.listenedMs, durationMs: cur.durationMs) {
                report = PlayReport(
                    trackURI: cur.trackURI,
                    contextURI: cur.contextURI,
                    contextIndex: cur.contextIndex,
                    shuffle: cur.shuffle,
                    startMs: wallMs >= cur.listenedMs ? wallMs - cur.listenedMs : 0,
                    endMs: wallMs,
                    durationMs: max(cur.listenedMs, 1),
                )
            }
        }
        if let uri, valid {
            current = Playing(
                trackURI: uri,
                contextURI: context.isEmpty ? uri : context,
                serial: observation.serial,
                contextIndex: observation.contextIndex,
                shuffle: observation.shuffle,
                listenedMs: 0,
                durationMs: observation.durationMs,
                lastTickMs: monotonicMs,
                wasPlaying: playing,
            )
        } else {
            current = nil
        }
        return report
    }
}
