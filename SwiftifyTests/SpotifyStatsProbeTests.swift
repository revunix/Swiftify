//
//  SpotifyStatsProbeTests.swift
//  SwiftifyTests
//
//  The probe's two decided halves: how protobuf is written by hand, and the bodies the phone
//  app builds for each stats RPC.
//

import Foundation
@testable import Swiftify
import Testing

struct SpotifyStatsProbeTests {
    /// Integers in protobuf are varints: seven bits a byte, little end first, high bit meaning
    /// "another byte follows".
    @Test func `a varint is packed seven bits at a time`() {
        #expect(protobufVarint(0) == Data([0x00]))
        #expect(protobufVarint(127) == Data([0x7F]))
        #expect(protobufVarint(128) == Data([0x80, 0x01]))
        #expect(protobufVarint(300) == Data([0xAC, 0x02]))
    }

    /// A field's tag is its number and its wire type in one varint: 0 for a varint, 2 for a
    /// length-delimited value.
    @Test func `a field carries its number and its wire type`() {
        #expect(protobufField(1, varint: 1) == Data([0x08, 0x01]))
        #expect(protobufField(2, varint: 2026) == Data([0x10]) + protobufVarint(2026))
        #expect(protobufBytes(1, Data([0xAA])) == Data([0x0A, 0x01, 0xAA]))
    }

    /// `google.protobuf.Timestamp` as the app sets it: seconds in field 1, no nanos.
    @Test func `a timestamp is its seconds alone`() {
        #expect(protobufTimestamp(seconds: 0) == Data([0x08, 0x00]))
        #expect(protobufTimestamp(seconds: 1_700_000_000) == Data([0x08]) + protobufVarint(1_700_000_000))
    }

    @Test func `an interval carries its start before its end`() {
        #expect(
            protobufInterval(start: Int64(1), end: Int64(2))
                == protobufBytes(1, protobufTimestamp(seconds: 1)) + protobufBytes(2, protobufTimestamp(seconds: 2)),
        )
    }

    /// `StatsDetailsIntervalRequest`: { 1: interval, 2: time zone, 3: details type }, over the
    /// last week as the phone's page opens on it.
    @Test func `a details request carries its interval, its zone and its type`() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let start: Int64 = 1_700_000_000 - 7 * 24 * 60 * 60
        let expected = protobufBytes(1, protobufInterval(start: start, end: 1_700_000_000))
            + protobufBytes(2, Data("Europe/Berlin".utf8))
            + protobufField(3, varint: 2)

        #expect(SpotifyStatsProbe.RequestKind.detailsTracks.body(now: now, timeZone: "Europe/Berlin") == expected)
    }

    /// `SummaryRequest` and `HighlightsListRequest` take a timestamp where the interval ones take
    /// an interval, and no details type at all.
    @Test func `a summary request carries a timestamp and a zone`() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let expected = protobufBytes(1, protobufTimestamp(seconds: 1_700_000_000)) + protobufBytes(2, Data("UTC".utf8))

        #expect(SpotifyStatsProbe.RequestKind.summary.body(now: now, timeZone: "UTC") == expected)
        #expect(SpotifyStatsProbe.RequestKind.highlights.body(now: now, timeZone: "UTC") == expected)
    }

    /// Each kind names the RPC whose schema it fills; three share one.
    @Test func `every kind names the rpc it belongs to`() {
        #expect(SpotifyStatsProbe.RequestKind.summary.method == "Summary")
        #expect(SpotifyStatsProbe.RequestKind.summaryInterval.method == "SummaryInterval")
        #expect(SpotifyStatsProbe.RequestKind.detailsTracks.method == "StatsDetailsInterval")
        #expect(SpotifyStatsProbe.RequestKind.detailsArtists.method == "StatsDetailsInterval")
        #expect(SpotifyStatsProbe.RequestKind.highlights.method == "HighlightsList")
    }

    /// The two the probe was built on: 16 is the account, 12 is the route.
    @Test func `a status number carries its name`() {
        #expect(GRPCStatus(code: 0, message: nil).name == "OK")
        #expect(GRPCStatus(code: 7, message: nil).name == "PERMISSION_DENIED")
        #expect(GRPCStatus(code: 12, message: nil).name == "UNIMPLEMENTED")
        #expect(GRPCStatus(code: 16, message: nil).name == "UNAUTHENTICATED")
        #expect(GRPCStatus(code: 99, message: nil).name == "UNKNOWN(99)")
    }
}
