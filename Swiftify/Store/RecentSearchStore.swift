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

    private(set) var entries: [Entry]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// A page that was opened from a search. Opening it again moves it to the front rather than
    /// listing it twice.
    func record(_ entry: Entry) {
        entries.removeAll { $0.identity == entry.identity }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(Self.limit))
        save()
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0.identity == entry.identity }
        save()
    }

    func clear() {
        entries = []
        defaults.removeObject(forKey: Self.key)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
