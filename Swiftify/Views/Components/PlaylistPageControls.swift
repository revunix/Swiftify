//
//  PlaylistPageControls.swift
//  Swiftify
//
//  The playlist page's own find field and sort, kept in one place so the toolbar's controls and
//  the page's list read the same thing.
//

import SwiftUI

@MainActor
@Observable
final class PlaylistPageControls {
    /// What the page's "Find in Playlist" field holds.
    var filter = ""
    /// The column the list is sorted by, and the way it runs; nil is the list's own order.
    var sortColumn: SortColumn?
    var sortAscending = true

    enum SortColumn {
        case title, artist, plays, duration, added
    }
}
