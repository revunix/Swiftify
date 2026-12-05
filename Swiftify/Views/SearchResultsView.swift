//
//  SearchResultsView.swift
//  Swiftify
//
//  A search's results, all kinds a few each or one kind in full.
//

import SwiftUI

/// The results of one search, under the scope picker: "Alle" shows a few of each kind, a single
/// scope all that have loaded and "Mehr laden" for the next page. A scope is a step in the
/// history (`Route.searchScope`).
struct SearchResultsView: View {
    let query: String
    let searchResults: SearchResults
    /// The one kind shown, or nil for all of them a few each.
    let scope: SearchKind?

    @Environment(AppStore.self) private var store
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(TrackService.self) private var trackService
    @Environment(SearchService.self) private var searchService
    @Environment(PlaybackViewModel.self) private var playbackViewModel

    /// How many of each kind "Alle" shows.
    private static let overviewLimit = 5

    /// The ids of a kind the page shows: none outside the scope, a few under "Alle", all of them
    /// under its own scope. Cut before the store lookup, so the rest are not looked up at all.
    private func shown(_ kind: SearchKind) -> ArraySlice<String> {
        let ids = searchResults.ids(for: kind)
        switch scope {
        case nil: return ids.prefix(Self.overviewLimit)
        case kind: return ids[...]
        default: return []
        }
    }

    var body: some View {
        // Each looked up once per redraw. An id the tables no longer hold, such as a playlist
        // deleted since the search, is left out.
        let tracks = shown(.tracks).compactMap { store.tracks[$0] }
        let artists = shown(.artists).compactMap { store.artists[$0] }
        let albums = shown(.albums).compactMap { store.albums[$0] }
        let playlists = shown(.playlists).compactMap { store.playlists[$0] }

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                scopeChips

                if tracks.isEmpty, artists.isEmpty, albums.isEmpty, playlists.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "search.no_results \(query)"), systemImage: "magnifyingglass")
                    } description: {
                        Text("search.no_results_description")
                    }
                    .padding(.top, 40)
                }

                if let topResult {
                    Text("search.top_result")
                        .font(.title2.bold())
                        .padding(.horizontal, 28)
                        .padding(.top, 24)

                    topResultCard(topResult)
                        .padding(.horizontal, 28)
                        .padding(.top, 8)
                }

                if !tracks.isEmpty {
                    SectionHeader(title: Text(SearchKind.tracks.title)) {
                        showAll(.tracks)
                    }
                    ForEach(tracks.enumerated(), id: \.element.id) { index, track in
                        TrackRow(
                            track: track,
                            index: index,
                            currentlyPlayingURI: playbackViewModel.currentTrackUri,
                            currentSection: .searchResults,
                            // The song itself, not its radio: a click on a search result names
                            // that result, and a station built from it is a different thing.
                            onDoubleTap: {
                                await playbackViewModel.play(uri: track.uri)
                            },
                        )
                        .padding(.horizontal, 12)
                    }
                }

                if !artists.isEmpty {
                    SectionHeader(title: Text(SearchKind.artists.title)) {
                        showAll(.artists)
                    }
                    cards(artists) { ArtistCard(artist: $0, size: 120) }
                }

                if !albums.isEmpty {
                    SectionHeader(title: Text(SearchKind.albums.title)) {
                        showAll(.albums)
                    }
                    cards(albums) { AlbumCard(album: $0, size: 140) }
                }

                if !playlists.isEmpty {
                    SectionHeader(title: Text(SearchKind.playlists.title)) {
                        showAll(.playlists)
                    }
                    cards(playlists) {
                        PlaylistCard(playlist: $0, subtitle: localizedTextString("metadata.by_owner", $0.ownerName), size: 140)
                    }
                }

                if let scope, !searchResults.exhausted.contains(scope) {
                    Button("search.load_more") {
                        Task { await searchService.loadMore(query: query, kind: scope) }
                    }
                    .disabled(searchService.loadingMore.contains(scope))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)
                }
            }
            .padding(.bottom, 24)
        }
        // On the count: the ids are hashed on every redraw otherwise, and a further page only
        // ever adds to them.
        .task(id: searchResults.trackIds.count) {
            await trackService.ensureFavoriteStatuses(trackIds: searchResults.trackIds)
        }
    }


    /// "All" and each kind as a glass chip, with what Spotify says the kind holds. The same glass
    /// as the start page's range picker: one container, so the chips sample the same glass.
    private var scopeChips: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                scopeChip(nil, Text("search.scope.all"), count: searchResults.totals.values.reduce(0, +))
                ForEach(SearchKind.allCases, id: \.self) { kind in
                    scopeChip(kind, Text(kind.title), count: searchResults.totals[kind] ?? 0)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
        // Never focused: a focused control takes the space bar, which plays and pauses.
        .focusable(false)
    }

    @ViewBuilder
    private func scopeChip(_ kind: SearchKind?, _ title: Text, count: Int) -> some View {
        let chip = Button {
            navigationCoordinator.showSearchScope(kind)
        } label: {
            HStack(spacing: 6) {
                title
                if count > 0 {
                    Text(verbatim: "\(count)")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 10)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)

        if scope == kind {
            chip.buttonStyle(.glassProminent)
        } else {
            chip.buttonStyle(.glass)
        }
    }

    @ViewBuilder
    private func showAll(_ kind: SearchKind) -> some View {
        let total = searchResults.totals[kind] ?? searchResults.ids(for: kind).count
        if scope == nil, total > Self.overviewLimit {
            Button("home.show_all") {
                navigationCoordinator.showSearchScope(kind)
            }
            .buttonStyle(.link)
        }
    }

    private enum TopResult {
        case artist(Artist)
        case album(Album)
        case playlist(Playlist)
        case track(Track)
    }

    /// Spotify's best guess at what was meant: an exact name match of any kind first, then an
    /// artist, then a playlist or an album, and a track last.
    private var topResult: TopResult? {
        guard scope == nil else { return nil }

        let needle = query.lowercased()
        let artists = searchResults.artistIds.compactMap { store.artists[$0] }
        let albums = searchResults.albumIds.compactMap { store.albums[$0] }
        let playlists = searchResults.playlistIds.compactMap { store.playlists[$0] }
        let tracks = searchResults.trackIds.compactMap { store.tracks[$0] }

        if let artist = artists.first(where: { $0.name.lowercased() == needle }) {
            return .artist(artist)
        }
        if let album = albums.first(where: { $0.name.lowercased() == needle }) {
            return .album(album)
        }
        if let playlist = playlists.first(where: { $0.name.lowercased() == needle }) {
            return .playlist(playlist)
        }
        if let track = tracks.first(where: { $0.name.lowercased() == needle }) {
            return .track(track)
        }
        if let artist = artists.first {
            return .artist(artist)
        }
        if let playlist = playlists.first {
            return .playlist(playlist)
        }
        if let album = albums.first {
            return .album(album)
        }
        if let track = tracks.first {
            return .track(track)
        }
        return nil
    }

    @ViewBuilder
    private func topResultCard(_ result: TopResult) -> some View {
        switch result {
        case let .artist(artist):
            topCard(
                title: artist.name,
                kind: "search.scope.artists",
                images: artist.images,
                symbol: "person.fill",
                shape: AnyShape(.circle),
            ) {
                navigationCoordinator.navigateToArtistSection(artistId: artist.id)
            }
        case let .album(album):
            topCard(
                title: album.name,
                kind: "search.scope.albums",
                images: album.images,
                symbol: "opticaldisc",
                shape: AnyShape(.rect(cornerRadius: 10)),
            ) {
                navigationCoordinator.navigateToAlbumSection(albumId: album.id)
            }
        case let .playlist(playlist):
            topCard(
                title: playlist.name,
                kind: "search.scope.playlists",
                images: playlist.images,
                symbol: "music.note.list",
                shape: AnyShape(.rect(cornerRadius: 10)),
            ) {
                navigationCoordinator.navigateToPlaylistSection(playlistId: playlist.id)
            }
        case let .track(track):
            topCard(
                title: track.name,
                kind: "search.scope.tracks",
                images: track.images,
                symbol: "music.note",
                shape: AnyShape(.rect(cornerRadius: 10)),
            ) {
                Task { await playbackViewModel.playRadio(trackUri: track.uri) }
            }
        }
    }

    private func topCard(
        title: String,
        kind: LocalizedStringKey,
        images: ImageSet,
        symbol: String,
        shape: AnyShape,
        action: @escaping () -> Void,
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Artwork(
                    images: images,
                    size: 96,
                    shape: shape,
                    symbol: symbol,
                    symbolFont: .system(size: 30),
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title3.bold())
                        .lineLimit(2)
                    Text(kind)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .glassCard(cornerRadius: 12)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    /// A row of cards under "Alle", a wrapping grid under the kind's own scope, where there can
    /// be dozens.
    @ViewBuilder
    private func cards<Entity: Identifiable>(_ entities: [Entity], card: @escaping (Entity) -> some View) -> some View {
        if scope == nil {
            CardRow(items: entities) { card($0) }
        } else {
            CardGrid {
                ForEach(entities) { card($0) }
            }
        }
    }
}

extension SearchKind {
    /// What the scope picker and its heading call it.
    var title: String {
        switch self {
        case .tracks: String(localized: "search.scope.tracks")
        case .artists: String(localized: "search.scope.artists")
        case .albums: String(localized: "search.scope.albums")
        case .playlists: String(localized: "search.scope.playlists")
        }
    }
}
