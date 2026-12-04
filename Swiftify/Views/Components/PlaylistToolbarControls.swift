//
//  PlaylistToolbarControls.swift
//  Swiftify
//
//  A playlist's trailing toolbar controls: the edit button, then the "…" menu and the sort.
//  The toolbar draws the Liquid Glass and the size. A control group or a hand-built capsule
//  paints a second plate, or none.
//

import SwiftUI

struct PlaylistEditToolbarButton: View {
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    var body: some View {
        Button {
            NotificationCenter.default.post(
                name: .showPlaylistEditDetails,
                object: navigationCoordinator.selectedPlaylistId,
            )
        } label: {
            Label("playlist.menu.edit_details", systemImage: "pencil")
        }
        .labelStyle(.iconOnly)
        .help("playlist.menu.edit_details")
        .accessibilityIdentifier("playlist.toolbar.edit")
    }
}

struct PlaylistSortMenu: View {
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    var body: some View {
        @Bindable var controls = navigationCoordinator.playlistControls

        Menu {
            Button("playlist.sort.order") {
                controls.sortColumn = nil
            }
            Divider()
            Button("table.song") {
                controls.sortColumn = .title
                controls.sortAscending = true
            }
            Button("table.artist") {
                controls.sortColumn = .artist
                controls.sortAscending = true
            }
            Button("table.time") {
                controls.sortColumn = .duration
                controls.sortAscending = true
            }
            Button("table.added") {
                controls.sortColumn = .added
                controls.sortAscending = false
            }
        } label: {
            Label("library.sort", systemImage: "arrow.up.arrow.down")
        }
        .labelStyle(.iconOnly)
        .menuIndicator(.hidden)
        .help("library.sort")
        .accessibilityIdentifier("playlist.toolbar.sort")
    }
}

