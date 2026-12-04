//
//  LoggedInToolbars.swift
//  Spotifly
//
//  Toolbar content extracted from LoggedInView.
//

import AppKit
import SwiftUI

struct LoggedInContentToolbar: ToolbarContent {
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(AppStore.self) private var store

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        NavigationHistoryToolbarItems()
        // Back and forward stay leading. The three playlist controls are the trailing
        // confirmation group, which sits against the search field. A flexible spacer and
        // `.primaryAction` both left them in the leading cluster.
        ToolbarSpacer(.flexible)
        if navigationCoordinator.selectedNavigationItem == .queue {
            ToolbarItem(placement: .confirmationAction) {
                ToolbarActionButton(title: "queue.scroll_to_current", systemImage: "arrow.down.to.line") {
                    NotificationCenter.default.post(name: .scrollToCurrentTrack, object: nil)
                }
            }
        }
        if navigationCoordinator.selectedNavigationItem == .albums {
            // In the trailing group with the playlist controls, against the search field.
            ToolbarItem(id: "albums.toolbar.sort") {
                AlbumSortPicker()
            }
        }
        if navigationCoordinator.selectedNavigationItem == .playlists,
           let playlistId = navigationCoordinator.selectedPlaylistId
        {
            // Only a playlist of one's own can be edited or have its cover changed; a
            // Spotify-owned one is followed or not, and its "…" menu offers exactly that.
            if store.playlists[playlistId]?.ownerId == store.userId {
                ToolbarItem(id: "playlist.toolbar.edit") {
                    PlaylistEditToolbarButton()
                }
            }
            ToolbarItem(id: "playlist.toolbar.more") {
                PlaylistMoreMenu()
            }
            ToolbarItem(id: "playlist.toolbar.sort") {
                PlaylistSortMenu()
            }
        }
    }
}

private struct AlbumSortPicker: View {
    @Environment(AlbumService.self) private var albumService

    var body: some View {
        Menu {
            ForEach(AlbumSort.allCases, id: \.self) { sort in
                Button {
                    Task { try? await albumService.setSort(sort) }
                } label: {
                    if sort == albumService.sort {
                        Label(String(localized: sort.title), systemImage: "checkmark")
                    } else {
                        Text(String(localized: sort.title))
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .frame(width: 28, height: 24)
                .contentShape(.rect)
        }
        .fixedSize()
        .help("library.sort")
    }
}

struct LoggedInDetailToolbar: ToolbarContent {
    @ToolbarContentBuilder
    var body: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            LoggedInContextToolbarActions()
        }
    }
}

/// Back and forward, one Liquid Glass capsule. The toolbar draws the glass; a control group
/// would paint its own, and hiding the shared plate takes the glass away.
private struct NavigationHistoryToolbarItems: ToolbarContent {
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                navigationCoordinator.navigateBackward()
            } label: {
                Image(systemName: "chevron.left")
            }
            .named(navigationCoordinator.backNavigationTitle.map { "nav.back_to \($0)" } ?? "nav.back")
            .disabled(!navigationCoordinator.canNavigateBackward)

            Button {
                navigationCoordinator.navigateForward()
            } label: {
                Image(systemName: "chevron.right")
            }
            .named(navigationCoordinator.forwardNavigationTitle.map { "nav.forward_to \($0)" } ?? "nav.forward")
            .disabled(!navigationCoordinator.canNavigateForward)
        }
    }
}

struct LoggedInContextToolbarActions: View {
    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService
    @Environment(ArtistService.self) private var artistService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    @Environment(PlaybackViewModel.self) private var playbackViewModel

    var body: some View {
        switch navigationCoordinator.selectedNavigationItem {
        case .albums:
            if let albumId = navigationCoordinator.selectedAlbumId,
               let album = store.albums[albumId]
            {
                albumToolbarActions(album: album)
            }
        case .artists:
            if let artistId = navigationCoordinator.selectedArtistId,
               let artist = store.artists[artistId]
            {
                artistToolbarActions(artist: artist)
            }
        case .playlists:
            if let playlistId = navigationCoordinator.selectedPlaylistId,
               let playlist = store.playlists[playlistId]
            {
                playlistToolbarActions(playlist: playlist)
            }
        default:
            EmptyView()
        }
    }

    /// The handoff's album toolbar.
    private func albumToolbarActions(album: Album) -> some View {
        shareAndMoreMenu(uri: album.uri) {
            Menu {
                PlaylistSubmenuContent(store: store, playlistService: playlistService) { playlistId in
                    addTracks(album.trackIds, toPlaylist: playlistId)
                }
            } label: {
                Label("track.menu.add_to_playlist", systemImage: "music.note.list")
            }
            .disabled(album.trackIds.isEmpty)

            Divider()

            if let artistId = album.artistId {
                Button("track.menu.go_to_artist", systemImage: "person") {
                    navigationCoordinator.navigateToArtistSection(artistId: artistId)
                }
            }
        }
    }

    private func addTracks(_ trackIds: [String], toPlaylist playlistId: String) {
        Task {
            do {
                try await playlistService.addTracksToPlaylist(playlistId: playlistId, trackIds: trackIds)
            } catch {
                playbackViewModel.errorMessage = String(localized: "error.add_to_playlist \(error.localizedDescription)")
            }
        }
    }

    /// The handoff's artist toolbar: nothing to queue, as an artist is not a list of tracks.
    private func artistToolbarActions(artist: Artist) -> some View {
        shareAndMoreMenu(uri: artist.uri, canQueue: false) {
            if store.userArtistIds.contains(artist.id) {
                Button("artist.menu.unfollow", systemImage: "person.badge.minus") {
                    NotificationCenter.default.post(name: .showArtistUnfollowConfirmation, object: artist.id)
                }
            } else {
                Button("artist.menu.follow", systemImage: "person.badge.plus") {
                    Task { try? await artistService.followArtist(artistId: artist.id) }
                }
            }
        }
    }

    /// The handoff's playlist toolbar.
    private func playlistToolbarActions(playlist: Playlist) -> some View {
        shareAndMoreMenu(uri: playlist.uri, showsShare: false) {
            Divider()

            if playlist.ownerId == store.userId {
                Button("playlist.menu.edit_details", systemImage: "pencil") {
                    NotificationCenter.default.post(name: .showPlaylistEditDetails, object: playlist.id)
                }
                Button("playlist.menu.choose_cover", systemImage: "photo") {
                    NotificationCenter.default.post(name: .showPlaylistCoverPicker, object: playlist.id)
                }
                Button("playlist.menu.remove_cover") {
                    NotificationCenter.default.post(name: .showPlaylistRemoveCoverConfirmation, object: playlist.id)
                }
                Button("playlist.menu.delete", systemImage: "trash", role: .destructive) {
                    NotificationCenter.default.post(name: .showPlaylistDeleteConfirmation, object: playlist.id)
                }
            } else if store.userPlaylistIds.contains(playlist.id) {
                Button("playlist.menu.unfollow", systemImage: "minus.circle") {
                    NotificationCenter.default.post(name: .showPlaylistUnfollowConfirmation, object: playlist.id)
                }
            } else {
                Button("playlist.menu.follow", systemImage: "plus.circle") {
                    Task { try? await playlistService.followPlaylist(playlistId: playlist.id) }
                }
            }
        }
    }

    /// Share, and a menu of Play, Play Next, what the page adds, and Copy Link.
    private func shareAndMoreMenu(
        uri: String,
        canQueue: Bool = true,
        showsShare: Bool = true,
        @ViewBuilder pageItems: @escaping () -> some View,
    ) -> some View {
        HStack(spacing: 8) {
            if showsShare {
                shareLink(for: uri)
            }

            ContextMoreMenu(uri: uri, canQueue: canQueue, pageItems: pageItems)
        }
    }

    @ViewBuilder
    private func shareLink(for uri: String) -> some View {
        if let link = SpotifyURI.webURL(uri).flatMap(URL.init(string:)) {
            ShareLink(item: link) {
                Label("action.share", systemImage: "square.and.arrow.up")
            }
            .labelStyle(.iconOnly)
            .help("action.share")
        }
    }

    private func copyLink(of uri: String) {
        guard let link = SpotifyURI.webURL(uri) else { return }
        NSPasteboard.copy(link)
    }
}

/// The shape every action in the context toolbar has: an icon-only button whose tooltip
/// repeats its own label.
private struct ToolbarActionButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .labelStyle(.iconOnly)
        .help(title)
    }
}

/// Play, Play Next, what the page adds, and Copy Link. The playlist toolbar hosts this in a
/// navigation control group, so it is a menu and nothing else — no stack, no glass of its own.
struct ContextMoreMenu<PageItems: View>: View {
    @Environment(PlaybackViewModel.self) private var playbackViewModel

    let uri: String
    var canQueue = true
    @ViewBuilder var pageItems: () -> PageItems

    var body: some View {
        Menu {
            Button("action.play", systemImage: "play.fill") {
                Task { await playbackViewModel.play(uri: uri) }
            }
            if canQueue {
                Button("track.menu.play_next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    Task { await playbackViewModel.addToQueue(uri: uri) }
                }
            }

            pageItems()

            Divider()

            Button("action.copy_link", systemImage: "link") {
                guard let link = SpotifyURI.webURL(uri) else { return }
                NSPasteboard.copy(link)
            }
        } label: {
            Label("action.more", systemImage: "ellipsis")
        }
        .labelStyle(.iconOnly)
        .menuIndicator(.hidden)
        .help("action.more")
    }
}

/// The playlist page's "…" menu: the shared actions, plus what only this page adds.
struct PlaylistMoreMenu: View {
    var playlist: Playlist?

    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    var body: some View {
        if let playlist = playlist ?? selectedPlaylist {
            ContextMoreMenu(uri: playlist.uri) {
                playlistItems(playlist)
            }
            .accessibilityIdentifier("playlist.toolbar.more")
        }
    }

    private var selectedPlaylist: Playlist? {
        guard let playlistId = navigationCoordinator.selectedPlaylistId else { return nil }
        return store.playlists[playlistId]
    }

    @ViewBuilder
    private func playlistItems(_ playlist: Playlist) -> some View {
        Divider()

        if playlist.ownerId == store.userId {
            Button("playlist.menu.edit_details", systemImage: "pencil") {
                NotificationCenter.default.post(name: .showPlaylistEditDetails, object: playlist.id)
            }
            Button("playlist.menu.choose_cover", systemImage: "photo") {
                NotificationCenter.default.post(name: .showPlaylistCoverPicker, object: playlist.id)
            }
            Button("playlist.menu.remove_cover") {
                NotificationCenter.default.post(name: .showPlaylistRemoveCoverConfirmation, object: playlist.id)
            }
            Button("playlist.menu.delete", systemImage: "trash", role: .destructive) {
                NotificationCenter.default.post(name: .showPlaylistDeleteConfirmation, object: playlist.id)
            }
        } else if store.userPlaylistIds.contains(playlist.id) {
            Button("playlist.menu.unfollow", systemImage: "minus.circle") {
                NotificationCenter.default.post(name: .showPlaylistUnfollowConfirmation, object: playlist.id)
            }
        } else {
            Button("playlist.menu.follow", systemImage: "plus.circle") {
                Task { try? await playlistService.followPlaylist(playlistId: playlist.id) }
            }
        }
    }
}
