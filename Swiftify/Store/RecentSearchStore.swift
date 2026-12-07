//
//  RecentSearchStore.swift
//  Swiftify
//
//  What the search page remembers: the pages opened out of a search, in the order they were
//  opened, as rows like the ones Spotify's own search shows before a query.
//

import SwiftUI

/// The account's last opened search results — a playlist, an album or an artist — kept on this
/// Mac.
///
/// **Entries, not queries.** The search page used to remember the words typed; those say nothing
/// about which playlist was opened, which is what a person is trying to get back to. The route
/// the app already navigates through carries the selection, so nothing new has to be tracked to
/// know what was opened — only where.
@MainActor
@Observable
final class RecentSearchStore {
    static let shared = RecentSearchStore()

    struct Entry: Codable, Identifiable, Hashable {
        enum Kind: String, Codable {
            case playlist, album, artist
        }

        let id: String
        let kind: Kind
        let name: String
        let subtitle: String?
        let imageURL: URL?

        var identity: String {
            "\(kind.rawValue):\(id)"
        }
    }

    /// How many entries are kept, as Spotify keeps a screenful and no more.
    static let limit = 12
    private static let key = "recentSearchEntries"
    /// How many searches the field's panel lists, which is not the same list: a query and the
    /// page it led to are both worth getting back to, and the words are cheaper to keep.
    static let queryLimit = 8
    private static let queriesKey = "recentSearchQueries"

    private(set) var entries: [Entry]
    /// The words that were searched for, most recent first. The field's panel lists these before
    /// anything is typed: a search is repeated far more often than a page is reopened.
    private(set) var queries: [String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        queries = defaults.stringArray(forKey: Self.queriesKey) ?? []
    }

    /// A page that was opened from a search. Opening it again moves it to the front rather than
    /// listing it twice.
    func record(_ entry: Entry) {
        entries.removeAll { $0.identity == entry.identity }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(Self.limit))
        save()
    }

    /// A search that was submitted, whole and as typed. Repeating one moves it to the front, and
    /// a query differing only in case is the same query.
    func recordQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        queries.removeAll { $0.compare(trimmed, options: .caseInsensitive) == .orderedSame }
        queries.insert(trimmed, at: 0)
        queries = Array(queries.prefix(Self.queryLimit))
        defaults.set(queries, forKey: Self.queriesKey)
    }

    func removeQuery(_ query: String) {
        queries.removeAll { $0.compare(query, options: .caseInsensitive) == .orderedSame }
        defaults.set(queries, forKey: Self.queriesKey)
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0.identity == entry.identity }
        save()
    }

    func clear() {
        entries = []
        queries = []
        defaults.removeObject(forKey: Self.key)
        defaults.removeObject(forKey: Self.queriesKey)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
