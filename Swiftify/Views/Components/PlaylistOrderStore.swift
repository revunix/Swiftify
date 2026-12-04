//
//  PlaylistOrderStore.swift
//  Swiftify
//
//  The order the user dragged their playlists and folders into, kept on this Mac: Spotify's
//  library query has no move of its own, so a refresh would otherwise put its order back.
//

import SwiftUI

@MainActor
@Observable
final class PlaylistOrderStore {
    static let shared = PlaylistOrderStore()

    private static let defaultsKey = "playlistRowOrder"
    private static let assignmentsKey = "playlistFolderAssignments"

    /// The folder a playlist was moved into, by playlist id: `""` is the library root. Kept here
    /// because Spotify's library query has no move between folders either.
    private(set) var assignments: [String: String]

    /// `PlaylistLibraryRow.id`s per parent: `""` for the library root, a folder uri for its
    /// contents. Folders are rows too, so they take a place like a playlist.
    private(set) var orders: [String: [String]]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        orders = defaults.dictionary(forKey: Self.defaultsKey) as? [String: [String]] ?? [:]
        assignments = defaults.dictionary(forKey: Self.assignmentsKey) as? [String: String] ?? [:]
    }

    /// Moves a playlist into a folder — nil for the library root — for this Mac. The change is
    /// local: Spotify's `libraryV3` cannot move a playlist between folders.
    func assign(_ playlistId: String, to parent: String?) {
        assignments[playlistId] = parent ?? ""
        defaults.set(assignments, forKey: Self.assignmentsKey)
    }

    /// The rows this level shows, with playlists moved elsewhere taken out and the ones moved
    /// here added, before the user's own order is applied.
    func shownRows(
        _ rows: [PlaylistLibraryRow],
        parent: String?,
        playlistIds: [String],
    ) -> [PlaylistLibraryRow] {
        let key = parent ?? ""
        let present = Set(rows.map(\.id))

        var shown = rows.filter { row in
            guard case let .playlist(id) = row else { return true }
            guard let assigned = assignments[id] else { return true }
            return assigned == key
        }

        for id in playlistIds where assignments[id] == key && !present.contains("playlist:\(id)") {
            shown.append(.playlist(id))
        }

        return ordered(shown, parent: parent)
    }

    /// `rows` in the order they were dragged into; what has no place yet keeps the order Spotify
    /// gave it, after the placed rows.
    func ordered(_ rows: [PlaylistLibraryRow], parent: String?) -> [PlaylistLibraryRow] {
        let placed = orders[parent ?? ""] ?? []
        guard !placed.isEmpty else { return rows }

        var rank: [String: Int] = [:]
        for (index, id) in placed.enumerated() {
            rank[id] = index
        }

        return rows.enumerated()
            .sorted { lhs, rhs in
                let left = rank[lhs.element.id] ?? placed.count + lhs.offset
                let right = rank[rhs.element.id] ?? placed.count + rhs.offset
                return left < right
            }
            .map { $0.element }
    }

    /// Puts the row at the index a drop names, within its own parent. A row dragged in from
    /// another folder names an id this parent does not hold, and is left alone.
    func insert(_ rowId: String, at index: Int, into rows: [PlaylistLibraryRow], parent: String?) {
        let key = parent ?? ""
        var ids = ordered(rows, parent: parent).map(\.id)

        guard let from = ids.firstIndex(of: rowId) else { return }
        ids.remove(at: from)

        // The index counts the rows as they stood, the dragged one included.
        var to = index
        if from < index {
            to -= 1
        }
        ids.insert(rowId, at: min(max(to, 0), ids.count))

        orders[key] = ids
        defaults.set(orders, forKey: Self.defaultsKey)
    }
}
