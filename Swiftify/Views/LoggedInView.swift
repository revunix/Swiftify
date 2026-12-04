//
//  LoggedInView.swift
//  Swiftify
//
//  Created by Ralph von der Heyden on 30.12.25.
//

import AppKit
import SwiftUI

struct LoggedInView: View {
    /// The store and services, which outlive this window; see `LoggedInSession`.
    let session: LoggedInSession
    let onLogout: () -> Void

    @Environment(WindowState.self) private var windowState

    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(\.openSettings) private var openSettings

    /// Where this window is, which goes with it.
    @State private var navigationCoordinator: NavigationCoordinator

    init(session: LoggedInSession, onLogout: @escaping () -> Void) {
        self.session = session
        self.onLogout = onLogout
        _navigationCoordinator = State(initialValue: NavigationCoordinator(store: session.store))
    }

    @State private var searchText = ""
    /// The Spotify search, set aside while a playlist page borrows the toolbar field.
    @State private var stashedSearchText: String?
    /// Set while the field's text is swapped for a role change, so that swap is not treated as
    /// the user clearing a search.
    @State private var isAdoptingSearchField = false

    /// Preferred sidebar column width. The 2-column and 3-column layouts use two
    /// distinct `NavigationSplitView` instances, so a width dragged in one is lost
    /// when switching to a section that swaps to the other. Driving the column's
    /// ideal width from this persisted value keeps the dragged width across the
    /// swap (and across launches).
    @AppStorage("sidebarColumnWidth") private var persistedSidebarWidth: Double = 250
    private static let sidebarMinWidth: CGFloat = 180
    private static let sidebarMaxWidth: CGFloat = 400

    var body: some View {
        Group {
            if windowState.isMiniPlayerMode {
                NowPlayingBarView()
            } else {
                NavigationSplitView {
                    sidebarView()
                        .navigationSplitViewColumnWidth(
                            min: Self.sidebarMinWidth,
                            ideal: CGFloat(persistedSidebarWidth),
                            max: Self.sidebarMaxWidth,
                        )
                } detail: {
                    HStack(spacing: 0) {
                        contentRegion
                        if windowState.isInspectorPresented {
                            // A fixed frame, moved in from the trailing edge: laying the drawer
                            // out at animating widths left its text soft at rest.
                            NowPlayingInspector()
                                .frame(width: NowPlayingInspector.width)
                                .frame(maxHeight: .infinity)
                                .clipped()
                                .transition(.move(edge: .trailing))
                        }
                    }
                    .clipped()
                    .animation(.smooth(duration: 0.3), value: windowState.isInspectorPresented)
                    // A hidden toolbar background still leaves the toolbar's safe-area inset,
                    // and the window's white background shows through it. Let the page run under
                    // the toolbar instead, so its own background is what the glass items float
                    // over.
                    .ignoresSafeArea(.container, edges: .top)
                }
                .navigationSplitViewStyle(.automatic)
                .toolbar {
                    LoggedInContentToolbar()
                }
                .toolbar {
                    // An album's or artist's own actions. A playlist's sit beside the history
                    // buttons; its filter is the window's search field, below.
                    if navigationCoordinator.needsThreeColumnLayout {
                        LoggedInDetailToolbar()
                    }
                }
                // Music's chrome: no bar behind the toolbar items, so the glass buttons and the
                // search field float over the page, with the content scrolling under them.
                // One field, on the split view: Spotify search, or — while a playlist page or
                // Favorites is open — that page's own filter. A second, hand-built field fights
                // the toolbar's glass.
                .searchable(text: $searchText, prompt: Text(searchPrompt))
                .onSubmit(of: .search) {
                    if searchFieldRole == .spotify {
                        performSearch()
                    }
                }
                .task {
                    watchPlaylistToolbarOrder()
                    // The toolbar builds its field after the view appears. The playlist controls
                    // are moved against it, and again after SwiftUI puts them back on the left.
                    for _ in 0 ..< 12 {
                        if setToolbarSearchFieldWidth(searchFieldWidthClearOfSidebar()) { break }
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                    while !Task.isCancelled {
                        bindToolbarSeparatorToSidebar()
                        if searchFieldRole == .playlist {
                            movePlaylistControlsBesideSearch()
                            setToolbarSearchFieldWidth(searchFieldWidthClearOfSidebar())
                        }
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                }
                // The field changes job with the page. A playlist keeps its filter; Favorites
                // starts empty; leaving either puts the Spotify search back.
                .onChange(of: searchFieldRole) { old, new in
                    adoptSearchField(from: old, to: new)
                }
                .onChange(of: searchText) { _, newValue in
                    if isAdoptingSearchField {
                        isAdoptingSearchField = false
                        return
                    }
                    if searchFieldRole == .playlist {
                        navigationCoordinator.playlistControls.filter = newValue
                    } else {
                        handleSearchTextChange(newValue)
                    }
                }
                .onChange(of: navigationCoordinator.displayedSearchQuery) { _, query in
                    // A search that finishes while a playlist borrows the field is what the
                    // field shows on the way back, not what it shows now.
                    if searchFieldRole == .playlist {
                        if let query {
                            stashedSearchText = query
                        }
                        return
                    }
                    if let query {
                        if query != searchText {
                            searchText = query
                        }
                    } else if navigationCoordinator.selectedNavigationItem == .searchResults {
                        searchText = ""
                    }
                }
            }
        }
        // The toolbar's glass items float over the page, as Music's do: no bar behind them.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // The scroll edge effect paints a light strip under the toolbar even with the toolbar
        // background hidden; the page runs under it instead.
        .scrollEdgeEffectHidden(true, for: .top)
        // The page runs under the traffic lights, with no titlebar band of its own.
        .background(WindowChromeConfigurator())
        .toolbar(removing: .title)
        .background(windowState.isMiniPlayerMode ? Color(NSColor.windowBackgroundColor) : Color.clear)
        .background(MouseNavigationButtons(coordinator: navigationCoordinator))
        // Inside the environment below, so the modifier reads the services from it.
        .modifier(LoggedInLifecycleModifier())
        .environment(session: session)
        .environment(navigationCoordinator)
        // Scene values, which the menu sees whenever the window is key, whatever has focus
        // inside it. The Navigate menu's ⌘1–⌘4, ⌘[ and ⌘] are the only registration of those
        // shortcuts.
        .focusedSceneValue(\.navigationCoordinator, navigationCoordinator)
        .focusedSceneValue(\.homeService, session.homeService)
        .onChange(of: session.store.searchCacheEvictionRevision) {
            navigationCoordinator.invalidateUnviewableRoutes()
        }
        // A failed search's page goes with its failure, from the history too.
        .onChange(of: session.store.failedSearch?.query) {
            navigationCoordinator.invalidateUnviewableRoutes()
        }
        .onChange(of: session.store.deletedEntitySelections) {
            navigationCoordinator.invalidateUnviewableRoutes()
        }
    }

    /// The content region — the detail column of the single, stable two-column
    /// NavigationSplitView. The 2- vs 3-column variation happens *here* (a single
    /// section view, or a list + detail HSplitView), so the sidebar column is never
    /// recreated and keeps its width across every section switch. The now-playing bar
    /// is overlaid here too, so it centers over this region (column 2, or columns
    /// 2+3) the way Apple Music does — no sidebar-width math.
    private var contentRegion: some View {
        Group {
            if navigationCoordinator.needsThreeColumnLayout {
                HSplitView {
                    // clamp(200, 28 %, 300) in the handoff.
                    contentRouter
                        .frame(minWidth: 200, idealWidth: 260, maxWidth: 300, maxHeight: .infinity)

                    LoggedInDetailRouterView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                contentRouter
            }
        }
        // Every pane fills the window's height, whatever it shows. The split view took the
        // height its panes asked for, so a page showing only an error message squeezed the
        // window to its few lines, and the bar below followed it into the window's middle.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Room under every scrolling page, so its end and its scroll bar stay clear of the bar
        // laid over it. It reaches the outermost scroll view of each pane, not the shelves inside,
        // and no `List`, which on macOS takes no content margins: Speakers leaves its own room.
        .contentMargins(.bottom, NowPlayingBarView.contentClearance)
        // The page runs under the transparent toolbar, but its content starts below it, as the
        // navbar's glass items need the room. An inset rather than padding keeps the page's own
        // background behind the toolbar instead of leaving the window's background there.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 56)
        }
        .overlay(alignment: .bottom) {
            NowPlayingBarView()
        }
        // Raised only when a play request had nowhere to go: Soloist, which plays for this Mac,
        // is not set up, and no other device is active. With a device active, playback goes
        // there and nothing is asked.
        .alert(
            "soloist.set_up_title",
            isPresented: Bindable(playbackViewModel).needsSoloist,
        ) {
            Button("soloist.open_settings") {
                openSettings()
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("soloist.set_up_message")
        }
    }

    /// The main content router with its content toolbar attached directly. Search is
    /// attached to the NavigationSplitView (see `body`), not here.
    private var contentRouter: some View {
        LoggedInContentRouterView(onLogout: onLogout, favoritesFilter: isFilteringFavorites ? searchText : "")
    }

    private func sidebarView() -> some View {
        SidebarView(
            selection: $navigationCoordinator.selectedNavigationItem,
            userProfile: session.store.userProfile,
            onRefresh: refreshAction(for: navigationCoordinator.selectedNavigationItem),
        )
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.width
        } action: { newWidth in
            // Persist the dragged width for launch restore, ignoring the ~0 width
            // reported while the sidebar is collapsed.
            guard newWidth >= Self.sidebarMinWidth, Double(newWidth) != persistedSidebarWidth else { return }
            persistedSidebarWidth = Double(newWidth)
        }
    }

    /// What the toolbar's one search field is doing. A playlist page borrows it to filter that
    /// page; Favorites borrows it the same way. Anywhere else it searches Spotify.
    private enum SearchFieldRole: Equatable {
        case spotify, favorites, playlist
    }

    private var searchFieldRole: SearchFieldRole {
        if navigationCoordinator.selectedNavigationItem == .favorites {
            .favorites
        } else if navigationCoordinator.selectedPlaylistId != nil {
            .playlist
        } else {
            .spotify
        }
    }

    private var searchPrompt: LocalizedStringKey {
        switch searchFieldRole {
        case .favorites: "favorites.filter_prompt"
        case .playlist: "playlist.filter"
        case .spotify: "search.prompt"
        }
    }

    /// Swaps the field's text when its role changes, without the swap looking like a search the
    /// user cleared.
    private func adoptSearchField(from old: SearchFieldRole, to new: SearchFieldRole) {
        if old == .playlist {
            navigationCoordinator.playlistControls.filter = searchText
        }

        switch new {
        case .playlist:
            if old == .favorites {
                stashedSearchText = navigationCoordinator.displayedSearchQuery ?? ""
            } else if old != .playlist {
                stashedSearchText = searchText
            }
            replaceSearchText(navigationCoordinator.playlistControls.filter)
        case .favorites:
            stashedSearchText = nil
            replaceSearchText("")
        case .spotify:
            if old == .favorites || old == .playlist {
                replaceSearchText(navigationCoordinator.displayedSearchQuery ?? stashedSearchText ?? "")
                stashedSearchText = nil
            }
        }
    }

    private func replaceSearchText(_ text: String) {
        guard searchText != text else { return }
        isAdoptingSearchField = true
        searchText = text
    }

    private var isFilteringFavorites: Bool {
        navigationCoordinator.selectedNavigationItem == .favorites
    }

    private func performSearch() {
        let query = searchText
        Task {
            debugLog("Search", "Starting search for: \(query)")
            await session.searchService.search(query: query)
            debugLog("Search", "After search - results: \(session.store.searchResults(for: query) != nil), error: \(session.store.failedSearch?.failure.message ?? "nil")")
            // The page opens for a failure too, to say so. The field can be cleared while the
            // request is in flight, which already left the results view; do not navigate back
            // into it behind the user.
            if !searchText.isEmpty {
                navigationCoordinator.navigateToSearchResults(query: query)
            }
        }
    }

    private func handleSearchTextChange(_ newValue: String) {
        guard newValue.isEmpty else { return }
        session.searchService.clearFailure()

        if navigationCoordinator.displayedSearchQuery != nil {
            navigationCoordinator.showSearchHome()
        }
    }

    /// What the toolbar's refresh button does in a section, or nil where there is nothing to
    /// fetch again, and so no button: the queue and Speakers are pushed by the player and the
    /// cluster. One switch for both, so a section cannot show a button that does nothing.
    ///
    /// The same load as pull-to-refresh and Try again. The service resets the paging, and the
    /// first page replaces the list, so the old one stays on screen until the answer arrives.
    /// The selection stays: one past the first page, or opened from elsewhere, is shown as the
    /// section's ephemeral entry, as after any other load.
    private func refreshAction(for section: NavigationItem?) -> (@MainActor @Sendable () async -> Void)? {
        switch section {
        case .playlists:
            {
                try? await session.playlistService.loadUserPlaylists(forceRefresh: true)
                try? await session.playlistService.loadPlaylistHierarchy(forceRefresh: true)
            }

        case .albums:
            {
                try? await session.albumService.loadUserAlbums(forceRefresh: true)
            }

        case .artists:
            {
                try? await session.artistService.loadUserArtists(forceRefresh: true)
            }

        case .favorites:
            {
                try? await session.trackService.loadFavorites(forceRefresh: true)
            }

        case .startpage:
            {
                await session.homeService.refresh()
            }

        case .searchResults, .queue, .speakers, .profile, nil:
            nil
        }
    }
}

/// Makes the window's content run under the traffic lights, as Music's does: a transparent
/// titlebar and a full-size content view. Nothing else about the window changes.
private struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configure(view.window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            configure(view.window)
        }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
    }
}
