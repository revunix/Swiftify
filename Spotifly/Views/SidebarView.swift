//
//  SidebarView.swift
//  Spotifly
//
//  Navigation sidebar for authenticated view
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NavigationItem: Hashable, Identifiable {
    case startpage
    case searchResults
    case favorites
    case playlists
    case albums
    case artists
    case queue
    case speakers
    case profile

    var id: String {
        switch self {
        case .startpage: "startpage"
        case .searchResults: "searchResults"
        case .favorites: "favorites"
        case .playlists: "playlists"
        case .albums: "albums"
        case .artists: "artists"
        case .queue: "queue"
        case .speakers: "speakers"
        case .profile: "profile"
        }
    }

    var title: String {
        switch self {
        case .startpage:
            String(localized: "nav.startpage")
        case .searchResults:
            String(localized: "nav.search")
        case .favorites:
            String(localized: "nav.favorites")
        case .playlists:
            String(localized: "nav.playlists")
        case .albums:
            String(localized: "nav.albums")
        case .artists:
            String(localized: "nav.artists")
        case .queue:
            String(localized: "nav.queue")
        case .speakers:
            String(localized: "nav.speakers")
        case .profile:
            String(localized: "nav.profile")
        }
    }

    var icon: String {
        switch self {
        case .startpage:
            "house.fill"
        case .searchResults:
            "magnifyingglass"
        case .favorites:
            "heart.fill"
        case .playlists:
            "music.note.list"
        case .albums:
            "opticaldisc"
        case .artists:
            "mic.fill"
        case .queue:
            "text.line.first.and.arrowtriangle.forward"
        case .speakers:
            "hifispeaker.2.fill"
        case .profile:
            "person.circle.fill"
        }
    }
}

/// What the sidebar can have selected: one of its sections, or one of the playlists it lists.
private enum SidebarSelection: Hashable {
    case section(NavigationItem)
    case playlist(String)
}

struct SidebarView: View {
    @Binding var selection: NavigationItem?
    var userProfile: UserProfile?
    /// The current section's refresh, shown at the top of the sidebar; nil where it has none.
    var onRefresh: (@MainActor @Sendable () async -> Void)?

    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    private static let mainNavItems: [NavigationItem] = [.startpage, .searchResults, .queue, .speakers]
    private static let libraryNavItems: [NavigationItem] = [.favorites, .albums, .artists]

    /// Folders whose contents are shown. Opening one asks for its children; closing keeps them
    /// cached, so reopening is instant.
    @State private var expandedFolders: Set<String> = []
    @State private var showNewPlaylist = false
    @State private var selectionTint: Color?

    /// The open playlist's artwork, which gives the sidebar the same cover tint as its page.
    private var selectedImages: ImageSet? {
        guard let playlistId = navigationCoordinator.selectedPlaylistId else { return nil }
        return store.playlists[playlistId]?.images
    }

    /// The list's own selection, which is a playlist while one is open: the playlists are rows
    /// of the sidebar rather than a section with a list of its own.
    private var listSelection: Binding<SidebarSelection?> {
        Binding {
            if let playlistId = navigationCoordinator.selectedPlaylistId {
                return .playlist(playlistId)
            }
            return selection.map(SidebarSelection.section)
        } set: { newValue in
            switch newValue {
            case let .section(item):
                selection = item
            case let .playlist(playlistId):
                navigationCoordinator.navigateToPlaylistSection(playlistId: playlistId)
            case nil:
                break
            }
        }
    }

    var body: some View {
        List(selection: listSelection) {
            Section {
                ForEach(Self.mainNavItems) { item in
                    navigationLink(for: item)
                }
            }

            Section("nav.library") {
                ForEach(Self.libraryNavItems) { item in
                    navigationLink(for: item)
                }
            }

            if !store.playlistHierarchyRows.isEmpty {
                Section("nav.playlists") {
                    PlaylistTreeRows(
                        rows: store.playlistHierarchyRows,
                        parentUri: nil,
                        expandedFolders: $expandedFolders,
                    )

                    LoadMoreRow(pagination: store.playlistHierarchyPagination) {
                        try? await playlistService.loadPlaylistHierarchy()
                    }
                }
            } else if !store.userPlaylists.isEmpty {
                // The flat list until the tree arrives, or instead of it when Spotify will not
                // answer the tree's own request.
                Section("nav.playlists") {
                    ForEach(store.userPlaylists) { playlist in
                        playlistLink(for: playlist)
                    }

                    LoadMoreRow(pagination: store.playlistsPagination) {
                        try? await playlistService.loadMorePlaylists()
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .tint(selectionTint ?? .accentColor)
        .task(id: selectedImages) {
            if let images = selectedImages {
                selectionTint = await CoverPalette.tint(for: images)
            } else {
                selectionTint = nil
            }
        }
        .safeAreaInset(edge: .bottom) {
            footer
        }
        .newPlaylistPrompt(
            isPresented: $showNewPlaylist,
            trackId: nil,
            onAdded: {},
        ) { created in
            navigationCoordinator.selectPlaylist(created.id)
        }
        .task {
            // The sidebar is the playlist list, so it loads them for the window. The flat list is
            // still needed by the overview and by everything keyed on `userPlaylistIds`.
            if !store.playlistHierarchyPagination.isLoaded {
                try? await playlistService.loadPlaylistHierarchy()
            }
            if !store.playlistsPagination.isLoaded {
                try? await playlistService.loadUserPlaylists()
            }
        }
    }

    private func playlistLink(for playlist: Playlist) -> some View {
        PlaylistSidebarRow(playlist: playlist)
    }

    private func navigationLink(for item: NavigationItem) -> some View {
        NavigationLink(value: SidebarSelection.section(item)) {
            if item == .queue {
                QueueRowLabel()
            } else {
                Label { Text(item.title) } icon: { SidebarIcon(systemName: item.icon) }
            }
        }
    }

    /// The account, which opens Profil, and the gear that opens Settings, on one row.
    private var footer: some View {
        HStack(spacing: 4) {
            Button {
                selection = .profile
            } label: {
                HStack(spacing: 8) {
                    ProfileAvatarView(userProfile: userProfile, size: 22)
                    Text(userProfile?.displayName ?? String(localized: "nav.profile"))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .padding(.horizontal, 8)
                .background(.quaternary.opacity(selection == .profile ? 1 : 0), in: .rect(cornerRadius: 7))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            // Refresh and New Playlist sit beside the gear, as Music's footer does, rather than
            // in a band over the list.
            if let onRefresh {
                Button {
                    Task { await onRefresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 20, height: 20)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .help("menu.refresh")
            }

            Button {
                showNewPlaylist = true
            } label: {
                Image(systemName: "plus")
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("playlist.new.title")

            SettingsLink {
                Label("nav.settings", systemImage: "gearshape")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .named("nav.settings")
        }
        // A band the width of the sidebar, not a box: playlist rows scrolling under it stay out
        // of the name, and it reads as the list's own footer rather than a floating card.
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// A playlist's row in the sidebar: its cover and name. Shared by the tree and the flat list the
/// sidebar falls back to.
private struct PlaylistSidebarRow: View {
    let playlist: Playlist

    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @AppStorage("sidebarPlaylistCoverSize") private var coverSize = 20.0

    @State private var rename = ""
    @State private var showRename = false
    @State private var showDelete = false
    @State private var showUnfollow = false

    private var isOwner: Bool {
        playlist.ownerId == store.userId
    }

    var body: some View {
        NavigationLink(value: SidebarSelection.playlist(playlist.id)) {
            HStack(spacing: 8) {
                if coverSize > 0 {
                    Artwork(
                        images: playlist.images,
                        size: CGFloat(coverSize),
                        imagePoints: 150,
                        shape: AnyShape(.rect(cornerRadius: 4)),
                        symbol: "music.note.list",
                        symbolFont: .system(size: CGFloat(coverSize) * 0.5),
                        placeholderWhileLoading: true,
                    )
                }

                Text(playlist.name)
                    .lineLimit(1)
            }
        }
        .contextMenu {
            if let link = SpotifyURI.webURL(playlist.uri) {
                Button("action.copy_link") {
                    NSPasteboard.copy(link)
                }
                Divider()
            }

            Button("playlist.edit_details.title") {
                rename = playlist.name
                showRename = true
            }

            Menu("playlist.move_to") {
                Button("playlist.move_to.library") {
                    PlaylistOrderStore.shared.assign(playlist.id, to: nil)
                }
                ForEach(
                    store.playlistFolders.values.sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    },
                    id: \.uri,
                ) { folder in
                    Button(folder.name) {
                        PlaylistOrderStore.shared.assign(playlist.id, to: folder.uri)
                    }
                }
            }

            if isOwner {
                Button("playlist.delete.action", role: .destructive) {
                    showDelete = true
                }
            } else {
                Button("playlist.unfollow.action", role: .destructive) {
                    showUnfollow = true
                }
            }
        }
        .alert("playlist.edit_details.title", isPresented: $showRename) {
            TextField("playlist.edit_details.name", text: $rename)
            Button("action.cancel", role: .cancel) {}
            Button("playlist.edit_details.save") {
                renamePlaylist()
            }
            .disabled(rename.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .alert("playlist.delete.title", isPresented: $showDelete) {
            Button("action.cancel", role: .cancel) {}
            Button("playlist.delete.action", role: .destructive) {
                deletePlaylist()
            }
        } message: {
            Text("playlist.delete.message \(playlist.name)")
        }
        .alert("playlist.unfollow.title", isPresented: $showUnfollow) {
            Button("action.cancel", role: .cancel) {}
            Button("playlist.unfollow.action", role: .destructive) {
                unfollowPlaylist()
            }
        } message: {
            Text("playlist.unfollow.message \(playlist.name)")
        }
    }

    private func renamePlaylist() {
        let name = rename.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }

        Task {
            do {
                try await playlistService.updatePlaylistDetails(playlistId: playlist.id, name: name)
            } catch {
                playbackViewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func deletePlaylist() {
        Task {
            do {
                try await playlistService.deletePlaylist(playlistId: playlist.id)
            } catch {
                playbackViewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func unfollowPlaylist() {
        Task {
            do {
                try await playlistService.unfollowPlaylist(playlistId: playlist.id)
            } catch {
                playbackViewModel.errorMessage = error.localizedDescription
            }
        }
    }
}

/// One level of Spotify's playlist folders. A folder is a row that opens in place, as Spotify's
/// own clients do, and its children — playlists and subfolders — are indented beneath it.
///
/// A view of its own rather than a function: the rows recurse, and a view type may contain itself
/// where an opaque `some View` may not.
private struct PlaylistTreeRows: View {
    let rows: [PlaylistLibraryRow]
    /// The folder these rows sit in, or nil at the library root. The drag order is kept per
    /// parent, since a playlist only moves among its siblings.
    var parentUri: String?
    var depth = 0
    @Binding var expandedFolders: Set<String>

    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService

    private var orderedRows: [PlaylistLibraryRow] {
        PlaylistOrderStore.shared.shownRows(rows, parent: parentUri, playlistIds: store.userPlaylistIds)
    }

    var body: some View {
        ForEach(orderedRows) { row in
            switch row {
            case let .playlist(playlistId):
                if let playlist = store.playlists[playlistId] {
                    PlaylistSidebarRow(playlist: playlist)
                        .padding(.leading, CGFloat(depth) * 14)
                        .onDrag {
                            NSItemProvider(object: row.id as NSString)
                        }
                }

            case let .folder(folderUri):
                if let folder = store.playlistFolders[folderUri] {
                    folderRow(folder)
                        .onDrag {
                            NSItemProvider(object: row.id as NSString)
                        }
                        .dropDestination(for: String.self) { ids, _ in
                            guard let id = ids.first, id.hasPrefix("playlist:") else { return false }
                            PlaylistOrderStore.shared.assign(
                                String(id.dropFirst("playlist:".count)),
                                to: folder.uri,
                            )
                            return true
                        }

                    if expandedFolders.contains(folderUri) {
                        PlaylistTreeRows(
                            rows: store.playlistFolderRows[folderUri] ?? [],
                            parentUri: folderUri,
                            depth: depth + 1,
                            expandedFolders: $expandedFolders,
                        )

                        LoadMoreRow(pagination: store.folderPagination(folderUri)) {
                            try? await playlistService.loadFolderContents(folderUri: folderUri)
                        }
                        .padding(.leading, CGFloat(depth + 1) * 14)
                    }
                }
            }
        }
        // A drop lands among these rows; the index is the place it named.
        .onInsert(of: [.plainText]) { index, providers in
            guard let provider = providers.first else { return }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let rowId = object as? String else { return }
                Task { @MainActor in
                    PlaylistOrderStore.shared.insert(rowId, at: index, into: rows, parent: parentUri)
                }
            }
        }
    }

    private func folderRow(_ folder: PlaylistFolder) -> some View {
        let isExpanded = expandedFolders.contains(folder.uri)

        return Button {
            if isExpanded {
                expandedFolders.remove(folder.uri)
            } else {
                expandedFolders.insert(folder.uri)
                Task {
                    try? await playlistService.loadFolderContents(folderUri: folder.uri)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10)

                SidebarIcon(systemName: "folder")
                Text(folder.name)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, CGFloat(depth) * 14)
    }
}

/// The queue's row, with a badge for the tracks still to come; a count of 0 shows none. A view
/// of its own, so the player's queue redraws this row alone. The badge is on the label, not the
/// link: on the link it took every row's selection highlight away.
private struct QueueRowLabel: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        Label { Text(NavigationItem.queue.title) } icon: { SidebarIcon(systemName: NavigationItem.queue.icon) }
            .badge(player.queueEntries.nextTracks.count)
    }
}

/// A row's icon, which picks its own colour: the accent in an active window, grey in an inactive
/// one, and the primary colour on the selected row's accent background. Left to the system's
/// tint, the icons of an active window dropped out, frame by frame, while Exposé animated it
/// (macOS 27.2). A plain SwiftUI sidebar does the same, so it is not Spotifly's, and only an icon
/// that follows `appearsActive` itself stayed put: how the label is built made no difference.
private struct SidebarIcon: View {
    let systemName: String
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.backgroundProminence) private var backgroundProminence

    var body: some View {
        Image(systemName: systemName)
            .foregroundStyle(style)
    }

    private var style: AnyShapeStyle {
        if backgroundProminence == .increased {
            AnyShapeStyle(.primary)
        } else if appearsActive {
            AnyShapeStyle(Color.accentColor)
        } else {
            AnyShapeStyle(.secondary)
        }
    }
}

// MARK: - Profile Avatar

struct ProfileAvatarView: View {
    let userProfile: UserProfile?
    var size: CGFloat = 32

    var body: some View {
        if let imageURL = userProfile?.imageURL {
            RetryingAsyncImage(url: imageURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    initialsView(for: userProfile?.displayName)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else if let displayName = userProfile?.displayName {
            initialsView(for: displayName)
        } else {
            Circle()
                .fill(.quaternary)
                .frame(width: size, height: size)
        }
    }

    private func initialsView(for name: String?) -> some View {
        let initials = String((name ?? "?").prefix(2)).uppercased()
        return Circle()
            .fill(Color.accentColor.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}
