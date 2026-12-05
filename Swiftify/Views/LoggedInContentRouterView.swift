//
//  LoggedInContentRouterView.swift
//  Swiftify
//
//  Routes the main logged-in content column based on coordinator state.
//

import SwiftUI

struct LoggedInContentRouterView: View {
    @Environment(AppStore.self) private var store
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(SearchService.self) private var searchService

    let onLogout: () -> Void
    /// The toolbar field's text, which filters Favorites while it shows.
    var favoritesFilter = ""

    /// The route's section's page, or a search's.
    ///
    /// Not a `NavigationStack`: the split view's detail column takes its pushes over and drops
    /// everything `LoggedInView` lays around the router, the now-playing bar among it. A search's
    /// all-tracks page is drawn here from the search's own results, so the search's state governs
    /// both of its pages.
    var body: some View {
        if let query = navigationCoordinator.displayedSearchQuery,
           let searchResults = store.searchResults(for: query)
        {
            SearchResultsView(query: query, searchResults: searchResults, scope: navigationCoordinator.current.searchScope)
                .navigationTitle("nav.search")
        } else if let query = navigationCoordinator.displayedSearchQuery,
                  let failure = store.searchFailure(for: query)
        {
            InlineLoadError(failure: failure) { await searchService.search(query: query) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("nav.search")
        } else {
            contentView
        }
    }

    @ViewBuilder
    private var contentView: some View {
        switch navigationCoordinator.selectedNavigationItem {
        case .startpage:
            HomeView()
                .navigationTitle("nav.startpage")

        case .favorites:
            FavoritesListView(filter: favoritesFilter)
                .navigationTitle("nav.favorites")

        case .stats:
            StatsView()
                .navigationTitle("nav.stats")

        case .playlists:
            if let playlistId = navigationCoordinator.selectedPlaylistId {
                PlaylistDetailView(playlistId: playlistId)
                    .id(playlistId)
            } else {
                PlaylistsOverviewView()
                    .navigationTitle("nav.playlists")
            }

        case .albums:
            if let albumId = navigationCoordinator.selectedAlbumId {
                AlbumDetailView(albumId: albumId)
                    .id(albumId)
            } else {
                AlbumsOverviewView()
                    .navigationTitle("nav.albums")
            }

        case .artists:
            // Reached only by opening an artist from an album, a playlist or a track: the
            // section has no sidebar row of its own.
            if let artistId = navigationCoordinator.selectedArtistId {
                ArtistDetailView(artistId: artistId)
                    .id(artistId)
            }

        case .queue:
            QueueListView()
                .navigationTitle("nav.queue")

        case .speakers:
            SpeakersView()
                .navigationTitle("nav.speakers")

        case .profile:
            // Drawn whether or not the profile loaded. `onLogout` is the app's logout, which
            // also stops playback — and which is the only way to clear a revoked grant from
            // inside the app, so it must not be gated on a request that the same revoked grant
            // would have failed.
            UserProfileView(userProfile: store.userProfile, onLogout: onLogout)

        case .searchResults:
            // The search page before a search; a query's results are drawn above.
            SearchHomeView()
                .navigationTitle("nav.search")

        case .none:
            Text("empty.select_item")
                .foregroundStyle(.secondary)
        }
    }
}
