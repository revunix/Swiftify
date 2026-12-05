//
//  PlaylistsOverviewView.swift
//  Swiftify
//
//  The Playlists section's own page: every playlist as a card, the account's own first and
//  Spotify's last. The sidebar lists them as rows; this is where "All Playlists" lands.
//

import SwiftUI

/// Every playlist the account has, in three groups: the ones it made, the ones it follows from
/// other people, and the ones Spotify makes.
///
/// **The owner decides the group, not the name.** Spotify's editorial and algorithmic playlists
/// are owned by `spotify` (and `spotifycharts`), a person's by their username, so the three
/// groups are a property of the response rather than a guess at what a name means.
struct PlaylistsOverviewView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService

    /// The Albums page's grid, to the pixel: the two pages are the same kind of page, and a card
    /// that is a third smaller here than there read as a different size of thing.
    private static let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 24, alignment: .top),
    ]

    private static let cardSize: CGFloat = 160

    private var ownPlaylists: [Playlist] {
        store.userPlaylists.filter { $0.ownerId == store.userId }
    }

    private var followedPlaylists: [Playlist] {
        store.userPlaylists.filter { $0.ownerId != store.userId && !isSpotifyPlaylist($0) }
    }

    private var spotifyPlaylists: [Playlist] {
        store.userPlaylists.filter(isSpotifyPlaylist)
    }

    private func isSpotifyPlaylist(_ playlist: Playlist) -> Bool {
        playlist.ownerId.lowercased().hasPrefix("spotify")
    }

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
                    LazyVStack(alignment: .leading, spacing: 0) {
                        section(Text("playlists.mine"), playlists: ownPlaylists)
                        section(Text("playlists.followed"), playlists: followedPlaylists)
                        section(Text("playlists.spotify"), playlists: spotifyPlaylists)

                        LoadMoreRow(pagination: store.playlistsPagination) {
                            try? await playlistService.loadMorePlaylists()
                        }
                        .padding(.top, 8)
                    }
                    .padding(.bottom, 32)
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

    /// One group, drawn the way the start page draws its rows: a heading with how many it holds,
    /// then the cards. A group with nothing in it is left out rather than shown empty.
    @ViewBuilder
    private func section(_ title: Text, playlists: [Playlist]) -> some View {
        if !playlists.isEmpty {
            SectionHeader(title: title) {
                Text(verbatim: "\(playlists.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 24) {
                ForEach(playlists) { playlist in
                    PlaylistCard(
                        playlist: playlist,
                        subtitle: localizedTextString("metadata.by_owner", playlist.ownerName),
                        size: Self.cardSize,
                    )
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
        }
    }
}
