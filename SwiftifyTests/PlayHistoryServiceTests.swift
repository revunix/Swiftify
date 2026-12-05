//
//  PlayHistoryServiceTests.swift
//  SwiftifyTests
//
//  The plays this app saw, as weeks and as a month's minutes.
//

import Foundation
@testable import Swiftify
import Testing

@MainActor
struct PlayHistoryServiceTests {
    private func service(_ entries: [PlayHistoryEntry]) -> PlayHistoryService {
        let file = FileManager.default.temporaryDirectory.appending(path: "play-history-\(UUID().uuidString).json")
        return PlayHistoryService(fileURL: file, entries: entries)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Plays are grouped by the week they fell in, the most recent week first, and a week names
    /// the track it played most.
    @Test func `plays are grouped into weeks, most recent first`() {
        let history = service([
            PlayHistoryEntry(trackId: "a", playedAt: date(2026, 11, 25)),
            PlayHistoryEntry(trackId: "b", playedAt: date(2026, 11, 26)),
            PlayHistoryEntry(trackId: "a", playedAt: date(2026, 11, 27)),
            PlayHistoryEntry(trackId: "c", playedAt: date(2026, 12, 1)),
        ])

        let weeks = history.weeks(calendar: calendar)

        #expect(weeks.count == 2)
        #expect(weeks.first?.start == calendar.dateInterval(of: .weekOfYear, for: date(2026, 12, 1))?.start)
        #expect(weeks.first?.plays == 1)
        #expect(weeks.last?.plays == 3)
        #expect(weeks.last?.topTrackId == "a")
    }

    @Test func `minutes count this month's plays by their durations`() {
        let history = service([
            PlayHistoryEntry(trackId: "a", playedAt: date(2026, 12, 2)),
            PlayHistoryEntry(trackId: "b", playedAt: date(2026, 12, 3)),
            PlayHistoryEntry(trackId: "c", playedAt: date(2026, 11, 3)),
        ])
        let durations = ["a": 60_000, "b": 120_000, "c": 600_000]

        let minutes = history.minutesThisMonth(calendar: calendar, durationMs: { durations[$0] }, now: date(2026, 12, 15))

        #expect(minutes == 3)
    }

    /// A play is written down, so the next launch's page still has it.
    @Test func `a play is kept for the next launch`() {
        let file = FileManager.default.temporaryDirectory.appending(path: "play-history-\(UUID().uuidString).json")
        let first = PlayHistoryService(fileURL: file, entries: [])
        first.record(trackId: "a", at: date(2026, 12, 2))

        let second = PlayHistoryService(fileURL: file)

        #expect(second.entries.map(\.trackId) == ["a"])
    }
}
