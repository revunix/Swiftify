//
//  PlaylistOrderStore.swift
//  Swiftify
//
//  The order a drag put the sidebar's playlists in, held only until Spotify has it.
//
//  The library's rootlist is Spotify's own order, and a move is written to it as it happens —
//  so this is not where the order lives. It holds the one move in flight: the list redraws
//  under the pointer at once, and the order Spotify answers replaces it when the write lands
//  (`PlaylistService.applyOrder`). A failed write drops the overlay too, which puts the rows
//  back where the account has them.
//

import SwiftUI

@MainActor
@Observable
final class PlaylistOrderStore {
    static let shared = PlaylistOrderStore()

    private static let pinsKey = "playlistPins"

    /// The playlists pinned into the sidebar's Library section, in the order they were pinned.
    /// Local like the order: no query this app speaks carries Spotify's own sidebar pin.
    private(set) var pins: [String]

    /// The row ids a level of the tree was dragged into, by parent: `""` for the library root,
    /// a folder uri for its contents. Not persisted — it describes one move, not a preference.
    private(set) var orders: [String: [String]]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pins = defaults.array(forKey: Self.pinsKey) as? [String] ?? []
        orders = [:]
    }

    /// Whether the sidebar lists it under the Library.
    func isPinned(_ playlistId: String) -> Bool {
        pins.contains(playlistId)
    }

    /// Pins a playlist into the Library section, or takes it out. Pinned rows keep the order they
    /// were pinned in, which a set could not.
    func togglePin(_ playlistId: String) {
        if let index = pins.firstIndex(of: playlistId) {
            pins.remove(at: index)
        } else {
            pins.append(playlistId)
        }
        defaults.set(pins, forKey: Self.pinsKey)
    }

    /// Puts pinned playlists in the order a drag left them. The pins are the library's own list,
    /// in the order they were pinned, and this is what a drag rewrites.
    func movePins(from source: IndexSet, to destination: Int) {
        var ids = pins
        let moving = source.sorted().map { ids[$0] }
        for index in source.sorted(by: >) {
            ids.remove(at: index)
        }

        // The destination counts the rows as they stood, the dragged ones included.
        let landing = destination - source.filter { $0 < destination }.count
        ids.insert(contentsOf: moving, at: min(max(landing, 0), ids.count))

        pins = ids
        defaults.set(pins, forKey: Self.pinsKey)
    }

    /// Puts the dragged row where another row of the same parent stands — **onto** a row rather
    /// than between two of them, because a `List`'s own insert handler stops firing after the
    /// order it reports has been rewritten once. A row dragged in from another folder names a row
    /// this parent does not hold, and is left alone.
    func move(_ rowId: String, before row: PlaylistLibraryRow, among rows: [PlaylistLibraryRow], parent: String?) {
        guard let index = ordered(rows, parent: parent).firstIndex(where: { $0.id == row.id }) else { return }
        insert(rowId, at: index, into: rows, parent: parent)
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
    }

    /// Spotify's order stands again: the overlays are what drags looked like before the writes.
    func clearOrders() {
        orders = [:]
    }

    /// Spotify's order stands again: the overlay is what a drag looked like before the write.
    func clearOrder(parent: String?) {
        orders[parent ?? ""] = nil
    }
}
