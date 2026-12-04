//
//  AlbumsOverviewView.swift
//  Spotifly
//
//  The Albums section's own page: every saved album as a card. An album opens from its card;
//  the section itself is the grid, as the playlists section is.
//

import SwiftUI

struct AlbumsOverviewView: View {
    @Environment(AppStore.self) private var store
    @Environment(AlbumService.self) private var albumService

    private static let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 24, alignment: .top),
    ]

    var body: some View {
        Group {
            if store.userAlbums.isEmpty {
                if store.albumsPagination.isLoading {
                    ProgressView("loading.albums")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let failure = store.albumsPagination.failure {
                    InlineLoadError(failure: failure) {
                        try? await albumService.loadUserAlbums(forceRefresh: true)
                    }
                } else {
                    ContentUnavailableView {
                        Label("empty.no_albums", systemImage: "square.stack")
                    } description: {
                        Text("empty.no_albums.description")
                    }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 24) {
                        ForEach(store.userAlbums) { album in
                            AlbumCard(album: album, size: 160)
                        }
                    }
                    .padding(24)

                    LoadMoreRow(pagination: store.albumsPagination) {
                        try? await albumService.loadMoreAlbums()
                    }
                }
                .refreshable {
                    try? await albumService.loadUserAlbums(forceRefresh: true)
                }
            }
        }
        .task {
            if store.userAlbums.isEmpty, !store.albumsPagination.isLoading {
                try? await albumService.loadUserAlbums()
            }
        }
    }
}
