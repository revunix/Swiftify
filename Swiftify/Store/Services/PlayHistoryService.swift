//
//  PlayHistoryService.swift
//  Swiftify
//
//  What this Mac has played through Swiftify, and when. The only listening history there is.
//

import Foundation

nonisolated struct PlayHistoryEntry: Codable, Equatable, Sendable {
    let trackId: String
    let playedAt: Date
}

/// The plays this app has seen, with their times.
///
/// **Spotify publishes lists, not history.** Its client APIs answer which tracks are played most
/// without a date or a count, and the numbered listening stats live in a mobile-only service that
/// refuses a desktop client (measured 2026-12-04: `503`, `grpc-status 7`). A week-by-week view has
/// to be built from what the app itself observed, then — a play it did not see is not in it.
@MainActor
@Observable
final class PlayHistoryService {
    /// One week's plays, as the page lists them.
    struct Week: Identifiable, Equatable {
        let start: Date
        let plays: Int
        /// The track played most that week, by id: the page names it from the store.
        let topTrackId: String?

        var id: Date { start }
    }

    /// How many plays are kept. A year of ordinary listening fits with room to spare, and the
    /// file stays small enough to write on every play.
    private static let limit = 20_000

    private(set) var entries: [PlayHistoryEntry] = []
    private let fileURL: URL

    /// A store of its own, on a file of its own: the tests must not write the app's history.
    init(fileURL: URL = PlayHistoryService.defaultURL, entries: [PlayHistoryEntry]? = nil) {
        self.fileURL = fileURL
        self.entries = entries ?? Self.load(from: fileURL)
    }

    nonisolated static var defaultURL: URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Swiftify", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "play-history.json")
    }

    /// One play, now. The caller records a change of track, so a pause does not count twice.
    func record(trackId: String, at date: Date = Date()) {
        entries.append(PlayHistoryEntry(trackId: trackId, playedAt: date))
        if entries.count > Self.limit {
            entries.removeFirst(entries.count - Self.limit)
        }
        save()
    }

    /// The last `limit` weeks that hold plays, most recent first.
    func weeks(limit: Int = 8, calendar: Calendar = .current) -> [Week] {
        var buckets: [Date: [PlayHistoryEntry]] = [:]
        for entry in entries {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: entry.playedAt)?.start else { continue }
            buckets[start, default: []].append(entry)
        }

        return buckets.keys.sorted(by: >).prefix(limit).map { start in
            let plays = buckets[start] ?? []
            let top = Dictionary(grouping: plays, by: \.trackId)
                .max { $0.value.count < $1.value.count }?
                .key
            return Week(start: start, plays: plays.count, topTrackId: top)
        }
    }

    /// How much of what was played this month has been heard, from the durations the store holds.
    func minutesThisMonth(calendar: Calendar = .current, durationMs: (String) -> Int?, now: Date = Date()) -> Int {
        guard let month = calendar.dateInterval(of: .month, for: now) else { return 0 }
        let total = entries
            .filter { month.contains($0.playedAt) }
            .compactMap { durationMs($0.trackId) }
            .reduce(0, +)
        return total / 60_000
    }

    // MARK: - The file

    private static func load(from url: URL) -> [PlayHistoryEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([PlayHistoryEntry].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(entries).write(to: fileURL, options: .atomic)
    }
}
