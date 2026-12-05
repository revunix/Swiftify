//
//  PlaylistOrderStoreTests.swift
//  SwiftifyTests
//
//  The sidebar's own order, its folder assignments and its pins — the parts Spotify's library
//  query does not carry, so nothing else can put them back.
//

import Foundation
@testable import Swiftify
import Testing

@MainActor
struct PlaylistOrderStoreTests {
    /// A store of its own, on defaults of its own: the shared one is the running app's.
    private func store() -> PlaylistOrderStore {
        let defaults = UserDefaults(suiteName: "PlaylistOrderStoreTests-\(UUID().uuidString)")
        return PlaylistOrderStore(defaults: defaults ?? .standard)
    }

    private let rows: [PlaylistLibraryRow] = [.playlist("a"), .playlist("b"), .playlist("c")]

    /// A row dropped onto another takes that row's place, which is what the sidebar does now that
    /// the list's index-answering insert handler is gone.
    @Test func `a row is placed where the row it landed on stands`() {
        let store = store()

        store.move("playlist:c", before: .playlist("a"), among: rows, parent: nil)

        #expect(store.ordered(rows, parent: nil) == [.playlist("c"), .playlist("a"), .playlist("b")])
    }

    /// The second drag is the one that used to do nothing: the order has already been rewritten
    /// once, and placing another row must still work.
    @Test func `a row can be placed again after the order has been rewritten`() {
        let store = store()

        store.move("playlist:c", before: .playlist("a"), among: rows, parent: nil)
        store.move("playlist:b", before: .playlist("c"), among: rows, parent: nil)

        #expect(store.ordered(rows, parent: nil) == [.playlist("b"), .playlist("c"), .playlist("a")])
    }

    /// A row dragged in from another folder names a row this level does not hold.
    @Test func `a row from elsewhere is left alone`() {
        let store = store()

        store.move("playlist:elsewhere", before: .playlist("a"), among: rows, parent: nil)

        #expect(store.ordered(rows, parent: nil) == rows)
    }

    /// A pinned playlist dragged within the Library takes the place the drop names, and the new
    /// order is what `pins` holds — it is the only record of it.
    @Test func `a pinned playlist is placed where the drop names`() {
        let store = store()
        store.togglePin("a")
        store.togglePin("b")
        store.togglePin("c")

        store.movePins(from: IndexSet(integer: 2), to: 0)

        #expect(store.pins == ["c", "a", "b"])
    }

    @Test func `pins keep the order they were made in, and unpinning removes one`() {
        let store = store()

        store.togglePin("b")
        store.togglePin("a")
        #expect(store.pins == ["b", "a"])
        #expect(store.isPinned("b"))

        store.togglePin("b")
        #expect(store.pins == ["a"])
        #expect(!store.isPinned("b"))
    }
}
