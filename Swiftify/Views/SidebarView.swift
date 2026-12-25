//
//  SidebarView.swift
//  Swiftify
//
//  Navigation sidebar for authenticated view
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NavigationItem: Hashable, Identifiable {
    case startpage
    case searchResults
    case stats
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
        case .stats: "stats"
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
        case .stats:
            String(localized: "nav.stats")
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
            "house"
        case .searchResults:
            "magnifyingglass"
        case .stats:
            "chart.bar"
        case .favorites:
            "heart"
        case .playlists:
            "music.note.list"
        case .albums:
            "square.stack"
        case .artists:
            "mic"
        case .queue:
            "list.bullet"
        case .speakers:
            "hifispeaker"
        case .profile:
            "person"
        }
    }

    /// The colour of the row's squircle badge, as Settings colours its own — one hue per area, so
    /// a row is recognised by its colour before its symbol is read.
    var color: Color {
        switch self {
        case .startpage: .green
        case .searchResults: .blue
        case .stats: .orange
        case .favorites: .pink
        case .playlists: .purple
        case .albums: .red
        case .artists: .teal
        case .queue: .indigo
        case .speakers: .cyan
        case .profile: .gray
        }
    }
}

/// What the sidebar can have selected: one of its sections, or one of the playlists it lists.
private enum SidebarSelection: Hashable {
    case section(NavigationItem)
    /// A playlist's row in the Playlists tree.
    case playlist(String)
    /// The same playlist's row under the Library. Two rows for one playlist need two slots: a
    /// `List` highlights every row whose value it holds, so one slot lit both.
    case pinnedPlaylist(String)
}

struct SidebarView: View {
    @Binding var selection: NavigationItem?
    var userProfile: UserProfile?
    /// The current section's refresh, shown at the top of the sidebar; nil where it has none.
    var onRefresh: (@MainActor @Sendable () async -> Void)?

    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(\.appAccent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    private static let mainNavItems: [NavigationItem] = [.startpage, .searchResults, .stats, .queue, .speakers]
    private static let libraryNavItems: [NavigationItem] = [.favorites, .albums]

    /// Folders whose contents are shown. Opening one asks for its children; closing keeps them
    /// cached, so reopening is instant.
    /// Whether the list holds the window's focus. A source list greys its selection when it does
    /// not, and the pages with a field of their own take that focus away the moment they open, so
    /// the list asks for it back after each navigation.
    @FocusState private var sidebarHasFocus: Bool

    @State private var expandedFolders: Set<String> = []
    @State private var showNewPlaylist = false
    @State private var showLocalFiles = false
    /// Which of a playlist's two rows the last click came from: its pin, or its row in the tree.
    /// The row clicked is the one marked, where before a pinned playlist always lit its pin — so a
    /// click on the row in the tree lit a row somewhere else in the sidebar.
    @State private var clickedPlaylistRow: (playlistId: String, isPin: Bool)?

    /// The list's own selection, which is a playlist while one is open: the playlists are rows
    /// of the sidebar rather than a section with a list of its own.
    private var listSelection: Binding<SidebarSelection?> {
        Binding {
            if let playlistId = navigationCoordinator.selectedPlaylistId {
                // A pinned playlist is represented by its pin: that is the row the account's
                // sidebar shows first, and the one a click on either row marks.
                return PlaylistOrderStore.shared.isPinned(playlistId)
                    ? .pinnedPlaylist(playlistId)
                    : .playlist(playlistId)
            }
            return selection.map(SidebarSelection.section)
        } set: { newValue in
            switch newValue {
            case .section(.playlists):
                // The page is the section's own, and opening it has to drop the playlist that
                // was showing — the binding alone would only swap the section under it.
                navigationCoordinator.selectNavigationItem(.playlists)
            case let .section(item):
                selection = item
            case let .playlist(playlistId):
                clickedPlaylistRow = (playlistId, false)
                navigationCoordinator.navigateToPlaylistSection(playlistId: playlistId)
            case let .pinnedPlaylist(playlistId):
                clickedPlaylistRow = (playlistId, true)
                navigationCoordinator.navigateToPlaylistSection(playlistId: playlistId)
            case nil:
                break
            }
        }
    }

    /// The DJ's context, as Spotify's own clients name it: the app's bundle compares the context
    /// that plays against this very uri. The feed, when it carries the DJ's shelf, names the same
    /// playlist with the account's word for it (`Dein DJ`), and the row takes that name and cover
    /// where it has them.
    private static let yourDJURI = "spotify:playlist:37i9dQZF1EYkqdzj48dyYq"

    /// The side of every footer control, so the account's capsule and the two circles stand one
    /// height. The glass adds the same padding around each, so their labels are sized alike.
    private static let footerButton: CGFloat = 26

    /// What the playlist tree's rows are inset by before a folder's own indent. The library's
    /// rows are a `Label`, which the list insets around its icon; a playlist's cover has no such
    /// inset, so without this every row of the tree sat a few points left of the rows above it.
    private static let treeInset: CGFloat = 6

    /// The side of a navigation row's squircle badge, the same badge Settings' sidebar uses.
    private static let navBadge: CGFloat = 20


    /// The DJ, which the sidebar lists as Spotify's own clients do.
    ///
    /// **It is a row that starts playback, not a page.** The DJ has none: its playlist is a context
    /// Spotify fills as it plays, so the click is a `play` — the same command a playlist's play
    /// button sends — and the row exists from launch, without waiting for the page's shelves.
    private var yourDJ: Playlist? {
        let playlistId = store.homeSections
            .first(where: \.isYourDJ)?
            .items
            .compactMap { item -> String? in
                if case let .playlist(id) = item { return id }
                return nil
            }
            .first

        return playlistId.flatMap { store.playlists[$0] }
    }

    /// What the row calls it: Spotify's own name for the account's DJ once the feed has said it,
    /// and the label until then — the same word in every language Spotify ships.
    private var yourDJName: String {
        yourDJ?.name ?? String(localized: "nav.dj")
    }

    var body: some View {
        sidebarList
            // No `.focusable()` here: it wraps the list in a focusable container of its own, and
            // focusing that left the table inside unfocused — which is why a row went grey on
            // the first click and green on the second, when the table itself took the focus.
            .focused($sidebarHasFocus)
            .onChange(of: selection) { _, _ in reclaimFocus() }
            .onChange(of: navigationCoordinator.selectedPlaylistId) { _, _ in reclaimFocus() }
            .onAppear { reclaimFocus() }
    }

    /// The sidebar's list, apart from the body so its long chain of sections is type-checked on
    /// its own: with the focus modifiers on top, the expression went past what the compiler would
    /// take in reasonable time.
    private var sidebarList: some View {
        List(selection: listSelection) {
            Section {
                ForEach(Self.mainNavItems) { item in
                    navigationLink(for: item)
                }
            }

            Section("nav.library") {
                // The DJ first, as Spotify's own clients put it: it is the newest of the app's
                // lists and starts playing rather than opening a page, so a row below two pages
                // read as one of them.
                Button {
                    Task { await playbackViewModel.play(uri: yourDJ?.uri ?? Self.yourDJURI) }
                } label: {
                    HStack(spacing: 10) {
                        SidebarIcon(systemName: "waveform")
                        Text(yourDJName)
                    }
                }
                .buttonStyle(.plain)

                ForEach(Self.libraryNavItems) { item in
                    navigationLink(for: item)
                }

                // Local files and the offline cache open in a sheet: the main content router
                // switches on `NavigationItem` in a file this feature does not change, so the row
                // presents the page itself rather than adding a section the router cannot draw.
                Button {
                    showLocalFiles = true
                } label: {
                    HStack(spacing: 10) {
                        SidebarIcon(systemName: "folder")
                        Text("nav.local_files")
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                // Pinned playlists are dragged into their own order, which is kept here and
                // nowhere else: no query this app speaks carries Spotify's sidebar pin.
                ForEach(pinnedPlaylists) { playlist in
                    // Not the list's selection: this row and the same playlist's row in the tree
                    // carry the same value, and a `List` highlights every row that carries it —
                    // so clicking a pin lit up two rows at once. The pin navigates instead.
                    PlaylistSidebarRow(
                        playlist: playlist,
                        isPin: true,
                        isSelected: isMarked(playlist.id, isPin: true),
                    )
                        .padding(.leading, Self.treeInset)
                        .padding(.vertical, 2)
                }
                .onMove { source, destination in
                    PlaylistOrderStore.shared.movePins(from: source, to: destination)
                }
            }

            if !store.playlistHierarchyRows.isEmpty {
                Section {
                    // Every playlist on one page, as Music's "All Playlists" does — the section's
                    // header above is the list itself, so this row is its way to the grid.
                    allPlaylistsRow
                    .padding(.leading, Self.treeInset)
                    .padding(.vertical, 2)

                    ForEach(playlistItems) { item in
                        playlistItemRow(item)
                    }
                    // The list's own reorder. It draws the line the row lands on and takes the
                    // drag itself, which a row-by-row `onDrag` in a sidebar `List` did not: that
                    // one stuttered and never marked where the drop would go.
                    .onMove { source, destination in
                        movePlaylistRow(from: source, to: destination)
                    }

                    LoadMoreRow(pagination: store.playlistHierarchyPagination) {
                        try? await playlistService.loadPlaylistHierarchy()
                    }
                } header: {
                    playlistsHeader
                }
            } else if !store.userPlaylists.isEmpty {
                // The flat list until the tree arrives, or instead of it when Spotify will not
                // answer the tree's own request.
                Section {
                    // Every playlist on one page, as Music's "All Playlists" does — the section's
                    // header above is the list itself, so this row is its way to the grid.
                    allPlaylistsRow
                    .padding(.leading, Self.treeInset)
                    .padding(.vertical, 2)

                    ForEach(store.userPlaylists) { playlist in
                        PlaylistSidebarRow(
                            playlist: playlist,
                            isSelected: isMarked(playlist.id, isPin: false),
                        )
                    }

                    LoadMoreRow(pagination: store.playlistsPagination) {
                        try? await playlistService.loadMorePlaylists()
                    }
                } header: {
                    playlistsHeader
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .sheet(isPresented: $showLocalFiles) {
            LocalFilesView()
        }
        // The list still owns the selection, so clicks and the keyboard work, but the system's
        // opaque accent fill is switched off and the rows draw the window's glass instead.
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

            // The table's own highlight returns when it is rebuilt, as opening the drawer does;
            // keep it off while the sidebar is on screen so the glass is the only selection.
            hideSidebarSelectionHighlight()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                hideSidebarSelectionHighlight()
            }
        }
    }

    // MARK: - The playlist tree

    /// One row of the Playlists section as the list draws it: a playlist, a folder, or a
    /// folder's "load more" row, each with how deep it sits.
    ///
    /// **Flattened, not nested.** The rows used to come from a view that recursed into open
    /// folders, which made the whole tree the content of *one* `List` row — so a drag never
    /// started (there was no row to grab) and no drop indicator could be drawn. A flat array of
    /// real rows is what the sidebar's `List` can drag, select and mark.
    private enum PlaylistSidebarItem: Identifiable {
        case playlist(id: String, depth: Int, parent: String?)
        case folder(uri: String, depth: Int, parent: String?)
        case loadMore(folderUri: String, depth: Int)

        var id: String {
            switch self {
            case let .playlist(id, _, _): "playlist:\(id)"
            case let .folder(uri, _, _): "folder:\(uri)"
            case let .loadMore(folderUri, _): "folder-more:\(folderUri)"
            }
        }
    }

    private var playlistItems: [PlaylistSidebarItem] {
        flattenPlaylistRows(store.playlistHierarchyRows, parent: nil, depth: 0)
    }

    private func flattenPlaylistRows(
        _ rows: [PlaylistLibraryRow],
        parent: String?,
        depth: Int,
    ) -> [PlaylistSidebarItem] {
        var items: [PlaylistSidebarItem] = []

        for row in PlaylistOrderStore.shared.ordered(rows, parent: parent) {
            switch row {
            case let .playlist(id):
                items.append(.playlist(id: id, depth: depth, parent: parent))

            case let .folder(uri):
                items.append(.folder(uri: uri, depth: depth, parent: parent))
                guard expandedFolders.contains(uri) else { continue }

                items += flattenPlaylistRows(
                    store.playlistFolderRows[uri] ?? [],
                    parent: uri,
                    depth: depth + 1,
                )
                if store.folderPagination(uri).hasMore {
                    items.append(.loadMore(folderUri: uri, depth: depth + 1))
                }
            }
        }

        return items
    }

    @ViewBuilder
    private func playlistItemRow(_ item: PlaylistSidebarItem) -> some View {
        switch item {
        case let .playlist(id, depth, _):
            if let playlist = store.playlists[id] {
                PlaylistSidebarRow(
                    playlist: playlist,
                    isSelected: isMarked(playlist.id, isPin: false),
                )
                .padding(.leading, CGFloat(depth) * 14 + Self.treeInset)
                .padding(.vertical, 2)
            }

        case let .folder(uri, depth, _):
            if let folder = store.playlistFolders[uri] {
                folderRow(folder, depth: depth)
            }

        case let .loadMore(folderUri, depth):
            LoadMoreRow(pagination: store.folderPagination(folderUri)) {
                try? await playlistService.loadFolderContents(folderUri: folderUri)
            }
            .padding(.leading, CGFloat(depth) * 14 + Self.treeInset)
            .padding(.vertical, 2)
        }
    }

    /// A row dragged to another place. The list hands over a flat index, so the row it lands on
    /// is what names the move: in front of that row, at whatever level it sits — a row inside a
    /// folder is how a playlist goes into one, and a row at the root is how it comes back out.
    ///
    /// Only a playlist moves. A folder's place is a group marker of the rootlist, and moving a
    /// group is a different write from this one.
    private func movePlaylistRow(from source: IndexSet, to destination: Int) {
        var items = playlistItems
        guard let from = source.first, from < items.count,
              case let .playlist(playlistId, _, _) = items[from]
        else { return }

        items.remove(at: from)
        let to = min(max(destination > from ? destination - 1 : destination, 0), items.count)

        // A folder's "load more" line is not a place; the row after it is.
        let nextIndex = items[to...].firstIndex { item in
            if case .loadMore = item { return false }
            return true
        }

        let rowId = "playlist:\(playlistId)"
        if let nextIndex, let anchor = libraryRow(of: items[nextIndex]) {
            let parent = parent(of: items[nextIndex])
            PlaylistOrderStore.shared.move(rowId, before: anchor, among: rows(in: parent), parent: parent)
            move(rowId, playlistId) { try await self.playlistService.movePlaylist(playlistId, before: anchor) }
        } else if let landing = items[..<to].last(where: { libraryRow(of: $0) != nil }),
                  let anchor = libraryRow(of: landing)
        {
            move(rowId, playlistId) { try await self.playlistService.movePlaylist(playlistId, after: anchor) }
        }
    }

    /// Runs a move at Spotify, and puts the rows back where the account has them if it fails.
    private func move(_ rowId: String, _ playlistId: String, _ write: @escaping () async throws -> Void) {
        Task {
            do {
                try await write()
            } catch {
                PlaylistOrderStore.shared.clearOrders()
                playbackViewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func libraryRow(of item: PlaylistSidebarItem) -> PlaylistLibraryRow? {
        switch item {
        case let .playlist(id, _, _): .playlist(id)
        case let .folder(uri, _, _): .folder(uri)
        case .loadMore: nil
        }
    }

    private func parent(of item: PlaylistSidebarItem) -> String? {
        switch item {
        case let .playlist(_, _, parent): parent
        case let .folder(_, _, parent): parent
        case .loadMore: nil
        }
    }

    private func rows(in parent: String?) -> [PlaylistLibraryRow] {
        parent.map { store.playlistFolderRows[$0] ?? [] } ?? store.playlistHierarchyRows
    }

    /// A folder's row: its chevron, its name, and the click that opens it in place.
    private func folderRow(_ folder: PlaylistFolder, depth: Int) -> some View {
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
            HStack(spacing: 8) {
                SidebarIcon(systemName: isExpanded ? "folder.fill" : "folder")
                Text(folder.name)
                    .lineLimit(1)
                Spacer(minLength: 0)
                // The disclosure is on the right, as the Finder and Music put a folder's, so the
                // folder's icon and name sit where a playlist's cover and name do instead of the
                // chevron pushing the whole row a chevron to the right.
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, CGFloat(depth) * 14 + Self.treeInset)
        .padding(.vertical, 2)
    }

    /// The row that opens every playlist on one page.
    private var allPlaylistsRow: some View {
        NavigationLink(value: SidebarSelection.section(.playlists)) {
            HStack(spacing: 10) {
                SidebarIcon(systemName: NavigationItem.playlists.icon)
                Text("playlists.all")
            }
        }
        .listRowBackground(SidebarSelectionBackground(
            isSelected: selection == .playlists && navigationCoordinator.selectedPlaylistId == nil,
        ))
    }

    /// The playlists' heading, with the button that makes one at its right edge — beside the
    /// section it belongs to, as Spotify's own clients have it, rather than in the window's footer
    /// where it read as a window command.
    private var playlistsHeader: some View {
        HStack(spacing: 4) {
            Text("nav.playlists")
            Spacer(minLength: 0)
            Button {
                showNewPlaylist = true
            } label: {
                // The glass is drawn here rather than by a button style, as the footer's is: a
                // style picks its ink from its tint, which came out black over the sidebar.
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .padding(3)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .controlSize(.mini)
            .help("playlist.new.title")
            // A section header ends where the sidebar's scroll area does, which puts a control on
            // it hard against the edge; the button keeps the inset a row's own control has.
            .padding(.trailing, 6)
        }
        // Never focused: a focused control takes the space bar, which plays and pauses.
        .focusable(false)
    }

    /// The playlists pinned into the Library, in the order they were pinned.
    private var pinnedPlaylists: [Playlist] {
        PlaylistOrderStore.shared.pins.compactMap { store.playlists[$0] }
    }

    /// Whether one of a playlist's rows is the marked one: the row last clicked, or — a playlist
    /// opened from elsewhere, as from a search result — its pin when it has one.
    private func isMarked(_ playlistId: String, isPin: Bool) -> Bool {
        guard navigationCoordinator.selectedPlaylistId == playlistId else { return false }
        if let clicked = clickedPlaylistRow, clicked.playlistId == playlistId {
            return clicked.isPin == isPin
        }
        return PlaylistOrderStore.shared.isPinned(playlistId) == isPin
    }

    private func navigationLink(for item: NavigationItem) -> some View {
        NavigationLink(value: SidebarSelection.section(item)) {
            if item == .queue {
                QueueRowLabel()
            } else {
                HStack(spacing: 10) {
                    SidebarIcon(systemName: item.icon)
                    Text(item.title)
                }
            }
        }
        .listRowBackground(SidebarSelectionBackground(isSelected: selection == item))
    }

    /// Takes the window's focus back for the list once the page has settled: the page's own
    /// field is put in place a moment after the switch and would take the focus again, so this
    /// asks twice — at once, and again after the field has appeared.
    private func reclaimFocus() {
        Task { @MainActor in
            sidebarHasFocus = true
            try? await Task.sleep(for: .milliseconds(120))
            sidebarHasFocus = true
        }
    }

    /// The account, which opens Profil, and the gear that opens Settings, on one row — three
    /// glass controls in one container, so they sample the same glass rather than three cards
    /// stacked on each other.
    private var footer: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                profileButton
                    .help("nav.profile")

                // Refresh sits beside the gear, as Music's footer does, rather than in a band
                // over the list. It stays in place on the pages that have nothing to refresh —
                // hidden, it made the two buttons beside the account jump when the profile
                // opened.
                Button {
                    if let onRefresh {
                        Task { await onRefresh() }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13))
                        // The secondary ink Apple Music's footer controls use: a light grey in both
                        // appearances. The system's glass style picks the ink from its tint, which
                        // is what came out black; the glass drawn here leaves the label's own.
                        .foregroundStyle(.secondary)
                        .frame(width: Self.footerButton, height: Self.footerButton)
                        // The glass takes a few points more than the glyph, as the system's glass
                        // button did around its label: drawn to the frame, the control read smaller.
                        .padding(3)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .disabled(onRefresh == nil)
                .help("menu.refresh")

                SettingsLink {
                    Label("nav.settings", systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .frame(width: Self.footerButton, height: Self.footerButton)
                        .padding(3)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .help("nav.settings")
                .named("nav.settings")
            }
        }
        // Never focused: a focused control takes the space bar, which plays and pauses.
        .focusable(false)
        // No band behind them: the controls are glass, and a strip of page under glass is what
        // the material is for. The list is inset above the row rather than scrolling behind it.
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    /// The signed-in account as a glass capsule: its picture and its name, the way the player bar
    /// names who is listening. It is prominent while the profile page is open.
    @ViewBuilder
    private var profileButton: some View {
        let button = Button {
            selection = .profile
        } label: {
            HStack(spacing: 8) {
                ProfileAvatarView(userProfile: userProfile, size: 20)
                Text(userProfile?.displayName ?? String(localized: "nav.profile"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    // A line of text centres on its line box, which reads a point low beside a
                    // circle; the name sits on the picture's centre instead.
                    .offset(y: -1)
            }
            .padding(.leading, 6)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            // One height, stated rather than implied: the row's box is what centres the picture
            // and the name together, so neither drifts when the avatar is an image one launch and
            // initials the next.
            .frame(height: Self.footerButton)
            // The same room around the row as the two circles have, so the three controls stand
            // one height again.
            .padding(.vertical, 3)
            .glassEffect(
                selection == .profile
                    ? .regular.tint(accent).interactive()
                    : .regular.interactive(),
                in: .capsule,
            )
            .contentShape(.capsule)
        }
        // The glass is drawn by the label, not by a button style: the system's glass style picks
        // the ink from its tint, and that is what came out black over the sidebar.
        button.buttonStyle(.plain)
    }
}

/// A playlist's row in the sidebar: its cover and name. Shared by the tree and the flat list the
/// sidebar falls back to.
private struct PlaylistSidebarRow: View {
    let playlist: Playlist
    /// Whether this row is the Library's pin rather than the tree's row, which decides the
    /// selection slot it takes. See `SidebarSelection`.
    var isPin = false
    /// Whether this is the row the playlist is marked at. See `SidebarView.isMarked`.
    var isSelected = false

    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @AppStorage("sidebarPlaylistCoverSize") private var coverSize = 20.0

    @State private var rename = ""
    @State private var showRename = false
    @State private var showDelete = false
    @State private var showUnfollow = false

    private var isOwner: Bool {
        playlist.ownerId == store.userId
    }

    /// The selection slot this row takes. See `SidebarSelection`.
    private var selectionValue: SidebarSelection {
        isPin ? .pinnedPlaylist(playlist.id) : .playlist(playlist.id)
    }

    private var label: some View {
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

    var body: some View {
        NavigationLink(value: selectionValue) {
            label
        }
        .contextMenu {
            if let link = SpotifyURI.webURL(playlist.uri) {
                Button("action.copy_link") {
                    NSPasteboard.copy(link)
                }
                Divider()
            }

            if PlaylistOrderStore.shared.isPinned(playlist.id) {
                Button("sidebar.unpin") {
                    PlaylistOrderStore.shared.togglePin(playlist.id)
                }
            } else {
                Button("sidebar.pin") {
                    PlaylistOrderStore.shared.togglePin(playlist.id)
                }
            }

            Button("playlist.edit_details.title") {
                rename = playlist.name
                showRename = true
            }

            Menu("playlist.move_to") {
                Button("playlist.move_to.library") {
                    movePlaylist { try await playlistService.movePlaylistToLibrary(playlist.id) }
                }
                ForEach(
                    store.playlistFolders.values.sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    },
                    id: \.uri,
                ) { folder in
                    Button(folder.name) {
                        movePlaylist { try await playlistService.movePlaylist(playlist.id, into: folder) }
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
        .listRowBackground(SidebarSelectionBackground(isSelected: isSelected))
        .dropDestination(for: SongDrag.self) { drags, _ in
            guard isOwner, let drag = drags.first else { return false }
            let playlistId = playlist.id
            let trackId = drag.trackId
            Task {
                do {
                    try await playlistService.addTracksToPlaylist(playlistId: playlistId, trackIds: [trackId])
                } catch {
                    playbackViewModel.errorMessage = error.localizedDescription
                }
            }
            return true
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

    /// A move of this row's own, from the context menu: the write goes to Spotify's rootlist,
    /// and the sidebar shows Spotify's order once the service has read it back.
    private func movePlaylist(_ move: @escaping () async throws -> Void) {
        Task {
            do {
                try await move()
            } catch {
                playbackViewModel.errorMessage = error.localizedDescription
            }
        }
    }
}

/// The queue's row, with a badge for the tracks still to come; a count of 0 shows none. A view
/// of its own, so the player's queue redraws this row alone. The badge is on the label, not the
/// link: on the link it took every row's selection highlight away.
private struct QueueRowLabel: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        HStack(spacing: 10) {
            SidebarIcon(systemName: NavigationItem.queue.icon)
            Text(NavigationItem.queue.title)
        }
        .badge(player.queueEntries.nextTracks.count)
    }
}

/// A row's icon, which picks its own colour: the accent in an active window, grey in an inactive
/// one, and the primary colour on the selected row's accent background. Left to the system's
/// tint, the icons of an active window dropped out, frame by frame, while Exposé animated it
/// (macOS 27.2). A plain SwiftUI sidebar does the same, so it is not Swiftify's, and only an icon
/// that follows `appearsActive` itself stayed put: how the label is built made no difference.
/// The glass the sidebar draws in place of the system's opaque selection fill.
private struct SidebarSelectionBackground: View {
    let isSelected: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if isSelected {
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            shape
                .glassEffect(
                    .regular
                        .tint(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.16))
                        .interactive(),
                    in: shape,
                )
                .overlay {
                    shape.strokeBorder(.white.opacity(colorScheme == .dark ? 0.10 : 0.45), lineWidth: 0.5)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 1)
        }
    }
}

/// Turns off the sidebar table's own selection highlight, so the rows can draw the glass
/// capsule themselves while the List keeps owning selection, keyboard navigation and clicks.
@MainActor
private func hideSidebarSelectionHighlight() {
    for window in NSApp.windows where window.isVisible {
        guard let content = window.contentView else { continue }

        func visit(_ view: NSView) {
            if let table = view as? NSTableView {
                let frame = table.convert(table.bounds, to: nil)
                // The sidebar's table is the one against the window's leading edge; the pages'
                // own tables sit to its right.
                if frame.minX < 100 {
                    table.selectionHighlightStyle = .none
                }
            }
            view.subviews.forEach(visit)
        }

        visit(content)
    }
}

private struct SidebarIcon: View {
    let systemName: String
    @Environment(\.backgroundProminence) private var backgroundProminence
    /// Read from the setting rather than the environment: the rows are built inside the
    /// sidebar's `List`, whose hosting kept an older accent in the environment.
    @AppStorage(AccentChoice.storageKey) private var accentChoice: AccentChoice = .system

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .regular))
            // One column for every row's icon, so the names start on one line however wide the
            // symbol is — the Finder's sidebar does the same.
            .frame(width: 20, alignment: .center)
            .foregroundStyle(style)
    }

    /// The app's own ink for an idle row, primary for the selected one — the way Music tints its
    /// sidebar's symbols: one colour for every row, so the list reads as one list, and a symbol
    /// that goes white on the selection rather than staying green there.
    private var style: AnyShapeStyle {
        backgroundProminence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(accentChoice.color)
    }
}

// MARK: - Profile Avatar

struct ProfileAvatarView: View {
    let userProfile: UserProfile?
    var size: CGFloat = 32

    @Environment(\.appAccent) private var accent

    var body: some View {
        if let imageURL = userProfile?.imageURL {
            // Downsampled to the size it is drawn at: without it the 300 px source is scaled by
            // SwiftUI, which ignores `.interpolation` on an `NSImage` and comes out soft.
            RetryingAsyncImage(url: imageURL, displayPoints: size) { phase in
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
            .fill(accent.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}
