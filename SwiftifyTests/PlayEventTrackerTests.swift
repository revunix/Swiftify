//
//  PlayEventTrackerTests.swift
//  SwiftifyTests
//

import Foundation
@testable import Swiftify
import Testing

struct PlayEventTrackerTests {
    private func observation(
        uri: String? = "spotify:track:one",
        playing: Bool = true,
        duration: UInt64 = 200_000,
        serial: UInt64 = 1,
    ) -> PlayObservation {
        PlayObservation(
            trackURI: uri,
            contextURI: "spotify:playlist:mix",
            contextIndex: 0,
            shuffle: false,
            durationMs: duration,
            isPlaying: playing,
            isLoading: false,
            serial: serial,
        )
    }

    @Test func `a track heard for 30 seconds reports when it stops`() {
        var tracker = PlayEventTracker()
        #expect(tracker.observe(observation(), monotonicMs: 1_000, wallMs: 10_000) == nil)
        #expect(tracker.observe(observation(playing: false), monotonicMs: 31_500, wallMs: 40_500) == nil)
        let report = tracker.observe(observation(uri: nil, playing: false), monotonicMs: 31_600, wallMs: 40_600)
        #expect(report?.trackURI == "spotify:track:one")
    }

    @Test func `a short track reports at half its length`() {
        var tracker = PlayEventTracker()
        #expect(tracker.observe(observation(duration: 40_000), monotonicMs: 0, wallMs: 100_000) == nil)
        #expect(tracker.observe(observation(playing: false, duration: 40_000), monotonicMs: 20_000, wallMs: 120_000) == nil)
        let report = tracker.observe(observation(uri: nil, playing: false, duration: 40_000), monotonicMs: 20_001, wallMs: 120_001)
        #expect(report?.trackURI == "spotify:track:one")
        #expect(report?.durationMs == 20_000)
    }

    @Test func `a paused track accumulates only playing time`() {
        var tracker = PlayEventTracker()
        _ = tracker.observe(observation(), monotonicMs: 0, wallMs: 0)
        _ = tracker.observe(observation(playing: false), monotonicMs: 20_000, wallMs: 20_000)
        _ = tracker.observe(observation(playing: false), monotonicMs: 100_000, wallMs: 100_000)
        #expect(tracker.observe(observation(uri: "spotify:track:two", playing: true, serial: 2), monotonicMs: 120_000, wallMs: 120_000) == nil)
    }

    @Test func `changing track reports the previous one`() {
        var tracker = PlayEventTracker()
        _ = tracker.observe(observation(), monotonicMs: 0, wallMs: 0)
        let report = tracker.observe(observation(uri: "spotify:track:two", serial: 2), monotonicMs: 35_000, wallMs: 35_000)
        #expect(report?.trackURI == "spotify:track:one")
    }

    @Test func `DJ speech is not reported`() {
        var tracker = PlayEventTracker()
        #expect(tracker.observe(observation(uri: "rustify:dj:1"), monotonicMs: 0, wallMs: 0) == nil)
        #expect(tracker.observe(observation(uri: "rustify:dj:1", playing: false), monotonicMs: 60_000, wallMs: 60_000) == nil)
    }
}
