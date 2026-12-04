//
//  PlaylistsOverviewView.swift
//  Spotifly
//
//  The Playlists section's own page: every playlist as a card. The sidebar lists them as rows;
//  this is where "Show all" on the startpage and the Playlists menu item land.
//

import SwiftUI

struct PlaylistsOverviewView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService

    private static let columns = [
        GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 24, alignment: .top),
    ]

    var body: some View {
        Group {
            if store.userPlaylists.isEmpty {
                if store.playlistsPagination.isLoading {
                    ProgressView("loading.playlists")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let failure = store.playlistsPagination.failure {
                    InlineLoadError(failure: failure) {
                        try? await playlistService.loadUserPlaylists(forceRefresh: true)
                    }
                } else {
                    ContentUnavailableView {
                        Label("empty.no_playlists", systemImage: "music.note.list")
                    } description: {
                        Text("empty.no_playlists.description")
                    }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 24) {
                        ForEach(store.userPlaylists) { playlist in
                            PlaylistCard(
                                playlist: playlist,
                                subtitle: localizedTextString("metadata.by_owner", playlist.ownerName),
                            )
                        }
                    }
                    .padding(24)

                    LoadMoreRow(pagination: store.playlistsPagination) {
                        try? await playlistService.loadMorePlaylists()
                    }
                }
                .refreshable {
                    try? await playlistService.loadUserPlaylists(forceRefresh: true)
                }
            }
        }
        .task {
            if store.userPlaylists.isEmpty, !store.playlistsPagination.isLoading {
                try? await playlistService.loadUserPlaylists()
            }
        }
    }
}
