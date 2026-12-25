//
//  PlayEventSenderTests.swift
//  SwiftifyTests
//
//  The protobuf shapes Spotify's listening-history receiver accepts.
//

import Foundation
@testable import Swiftify
import Testing

struct PlayEventSenderTests {
    private static let report = PlayReport(
        trackURI: "spotify:track:3FZoov0ORtnr8TznSNI1y2",
        contextURI: "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M",
        contextIndex: 0,
        shuffle: false,
        startMs: 0,
        endMs: 1_797_933_862_889,
        durationMs: 198_840,
    )

    @Test func `resume body matches rustify's recorded layout`() {
        #expect(PlayEventWire.resumeBody(Self.report).hexString
            == "121c73706f746966793a6c6973743a706c61792d686973746f72793a763122361226322473706f746966793a747261636b3a33465a6f6f76304f52746e7238547a6e534e493179321a0c08a696a9d90610c0a0f4a703")
    }

    @Test func `presence body keeps both track fields`() {
        let body = PlayEventWire.presenceBody(Self.report)
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains(Self.report.trackURI))
        #expect(text.contains(Self.report.contextURI))
    }

    @Test func `only completed tracks after the threshold count`() {
        #expect(PlayEventWire.shouldReport(listenedMs: 30_000, durationMs: 200_000))
        #expect(PlayEventWire.shouldReport(listenedMs: 100_000, durationMs: 180_000))
        #expect(!PlayEventWire.shouldReport(listenedMs: 20_000, durationMs: 200_000))
        #expect(PlayEventWire.reportable("spotify:track:abc"))
        #expect(PlayEventWire.reportable("spotify:episode:abc"))
        #expect(!PlayEventWire.reportable("rustify:dj:1"))
    }

    @Test func `events body contains both raw core streams and installation id`() {
        let install = Data(repeating: 0xab, count: 16)
        let seqID = Data(repeating: 0xcd, count: 20)
        let body = PlayEventWire.eventsBody(
            Self.report,
            install: install,
            sequenceID: seqID,
            seq1: 1,
            seq2: 2,
            deviceName: "Swiftify",
        )
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("RawCoreStreamSegment"))
        #expect(text.contains("RawCoreStream"))
        #expect(text.contains(Self.report.trackURI))
        #expect(body.count > 1000)
    }
}
