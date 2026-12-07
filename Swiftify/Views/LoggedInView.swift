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
    /// The accent the field's panel is drawn in, which a window of its own does not inherit.
    @Environment(\.appAccent) private var accent

    /// Where this window is, which goes with it.
    @State private var navigationCoordinator: NavigationCoordinator

    init(session: LoggedInSession, onLogout: @escaping () -> Void) {
        self.session = session
        self.onLogout = onLogout
        _navigationCoordinator = State(initialValue: NavigationCoordinator(store: session.store))
    }

    /// The colour the open page takes from its cover, which the sidebar takes too.
    @State private var pageTint: Color?

    @State private var searchText = ""
    /// The Spotify search, set aside while a playlist page borrows the toolbar field.
    @State private var stashedSearchText: String?
    /// Set while the field's text is swapped for a role change, so that swap is not treated as
    /// the user clearing a search.
    @State private var isAdoptingSearchField = false
    /// Where the toolbar's field sits, so the suggestions can hang directly under it.
    @State private var searchFieldPlacement: SearchFieldPlacement?
    /// Whether the field is being typed into. The suggestions hang under it while it is, and go
    /// with the focus, not with the query: a search that was submitted stays on the page, and
    /// the words stay in the field, until something else is clicked.
    @State private var isSearchFieldEditing = false
    /// The row of the panel the field's arrow keys have walked to, and what Return takes.
    @State private var highlightedSuggestion: Int?
    @State private var suggestionTask: Task<Void, Never>?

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
                        // The colour the open page takes from its cover, behind the list.
                        .background { SidebarBackdrop(tint: pageTint) }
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
                .onPreferenceChange(PageTintKey.self) { pageTint = $0 }
                .toolbar {
                    // The field goes in after the arrows, in the same leading cluster: a second
                    // `.toolbar` builder put it in the cluster ahead of them, against the sidebar.
                    LoggedInContentToolbar()
                    searchToolbar
                }
                .toolbar {
                    // An artist's own actions. A playlist's sit beside the history buttons; its
                    // filter is the window's search field, below.
                    if navigationCoordinator.selectedNavigationItem == .artists {
                        LoggedInDetailToolbar()
                    }
                }
                // Attached to the split view, not placed beside it: a sibling in this group
                // took the window's space and squeezed the split view into its top half.
                .background { searchObservers }
            }
        }
        // The panel is a window of its own, updated from here (see `SearchPanelController`).
        .background {
            SearchPanelWindow(
                items: searchPanelItems,
                highlight: highlightedSuggestion,
                isEditing: isSearchFieldEditing,
                placement: searchFieldPlacement,
                accent: accent,
                activate: activateSuggestion,
                onDismiss: { endToolbarSearchFieldEditing() },
            )
        }
        // The toolbar's glass items float over the page, as Music's do: no bar behind them.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // The scroll edge effect paints a light strip under the toolbar even with the toolbar
        // background hidden; the page runs under it instead.
        .scrollEdgeEffectHidden(true, for: .top)
        // The page runs under the traffic lights, with no titlebar band of its own.
        .toolbar(removing: .title)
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

    /// The field itself, in the toolbar's leading cluster beside the arrows.
    private var searchToolbar: some ToolbarContent {
        LoggedInSearchToolbarItem(
            text: $searchText,
            prompt: String(localized: searchPrompt),
            isEditing: { editing in
                if !editing { rememberTypedSearch() }
                isSearchFieldEditing = editing
                // Clicking into the field once a search is on the page takes the words out of it, as
                // the system's own search field does: what hangs under it is then the searches made
                // before, not the one already shown.
                if editing, searchFieldRole == .spotify,
                   let query = navigationCoordinator.displayedSearchQuery,
                   searchText == query
                {
                    RecentSearchStore.shared.recordQuery(query)
                    (toolbarSearchField as? OmniSearchField)?.setTextWithoutEndingEdit("")
                    replaceSearchText("")
                }
            },
            onSubmit: { _ in submitHighlight() },
            onMove: { step in
                moveHighlight(step)
                return !searchPanelItems.isEmpty
            },
        )
    }

    /// The window's chrome: the keys that walk the panel under the toolbar's search field.
    ///
    /// **A field of the app's own, beside the history buttons.** SwiftUI's `.searchable` puts its
    /// field where the system decides — in the toolbar's principal position, centred in the whole
    /// toolbar, which spans the Now Playing drawer too, so the field sat over it — and keeps the
    /// arrow keys for itself, which the panel needs. The field is `ToolbarSearchField`, a toolbar
    /// item of the app's own in the leading cluster; what hangs under it is a window of its own,
    /// drawn from `SearchPanelWindow` in `body`, and its keys are read here.
    private var searchObservers: some View {
        Color.clear
            // Up, Down and Return, read before the field editor walks its own text: the field keeps
            // the focus while it is typed into, so the panel cannot take the keys itself.
            .background {
                SearchPanelKeyboard(onMove: moveHighlight, onSubmit: submitHighlight)
            }
            // The click monitor ends editing without the field's delegate seeing a resign: clear
            // the state here so a SwiftUI update cannot show the panel again.
            .onReceive(NotificationCenter.default.publisher(for: .toolbarSearchFieldEditingEnded)) { _ in
                isSearchFieldEditing = false
                highlightedSuggestion = nil
            }
            .task {
                // The toolbar builds its item after the view appears; its placement is read again
                // while the window is resized.
                while !Task.isCancelled {
                    searchFieldPlacement = searchFieldPlacementInContent()
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
            .onChange(of: searchText) { _, newValue in
                highlightedSuggestion = nil
                // A focus that cleared the field is not the user deleting a search.
                if isAdoptingSearchField {
                    isAdoptingSearchField = false
                    return
                }
                guard searchFieldRole == .spotify else {
                    navigationCoordinator.playlistControls.filter = newValue
                    return
                }
                handleSearchTextChange(newValue)
            }
            .onChange(of: navigationCoordinator.displayedSearchQuery) { _, query in
                adoptDisplayedQuery(query)
            }
            .onChange(of: searchFieldRole) { old, new in
                adoptSearchField(from: old, to: new)
            }
            // Opening another section is not a click in the field, and the field keeps the focus
            // through it: the panel would hang over the page that just opened, and Space would type
            // into the field rather than reach Play/Pause.
            .onChange(of: navigationCoordinator.selectedNavigationItem) { _, _ in
                endToolbarSearchFieldEditing()
            }
            .onChange(of: navigationCoordinator.selectedPlaylistId) { _, _ in
                endToolbarSearchFieldEditing()
            }
    }

    /// The panel's rows: recent searches and opened pages while the field is empty, then the
    /// search itself and a few songs, artists, albums and playlists for the words in it.
    private var searchPanelItems: [SearchPanelItem] {
        guard searchFieldRole == .spotify else { return [] }
        return SearchPanel.items(
            query: searchText,
            store: session.store,
            recents: RecentSearchStore.shared.queries,
            recentPages: RecentSearchStore.shared.entries,
        )
    }

    /// Walks the mark down the panel's rows, as the field's own arrows do.
    private func moveHighlight(_ step: Int) {
        let count = searchPanelItems.count
        guard count > 0 else { return }
        let next = (highlightedSuggestion ?? -1) + step
        highlightedSuggestion = min(max(next, 0), count - 1)
    }

    /// Return in the field: the marked row, or a search for the words in it. Returns whether a
    /// row was opened, so the key press is the panel's and not the field's.
    @discardableResult
    private func submitHighlight() -> Bool {
        if let index = highlightedSuggestion, index < searchPanelItems.count {
            activateSuggestion(searchPanelItems[index])
            return true
        }
        endToolbarSearchFieldEditing()
        performSearch()
        return true
    }

    /// A row of the panel, taken: the words are searched for, the page is opened.
    private func activateSuggestion(_ item: SearchPanelItem) {
        let typed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let query = item.query {
            replaceSearchText(query)
            endToolbarSearchFieldEditing()
            performSearch()
            return
        }

        if !typed.isEmpty { RecentSearchStore.shared.recordQuery(typed) }
        rememberOpened(item)
        endToolbarSearchFieldEditing()
        switch item.kind {
        case let .playlist(id): navigationCoordinator.navigateToPlaylistSection(playlistId: id)
        case let .album(id): navigationCoordinator.navigateToAlbumSection(albumId: id)
        case let .artist(id): navigationCoordinator.navigateToArtistSection(artistId: id)
        case let .track(id):
            if let uri = session.store.tracks[id]?.uri {
                Task { await playbackViewModel.playRadio(trackUri: uri) }
            }
        case .query, .search: break
        }
    }

    /// The words that found something, kept when the field is left. A suggestion search does
    /// not remember each keystroke; the words still in the field when editing ends are the search.
    private func rememberTypedSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, session.store.searchResults(for: query) != nil else { return }
        RecentSearchStore.shared.recordQuery(query)
    }

    /// A page opened from the panel, even when the search page is not the one underneath.
    private func rememberOpened(_ item: SearchPanelItem) {
        let entry: RecentSearchStore.Entry? = switch item.kind {
        case let .playlist(id):
            .init(id: id, kind: .playlist, name: item.title, subtitle: item.subtitle, imageURL: item.imageURL)
        case let .album(id):
            .init(id: id, kind: .album, name: item.title, subtitle: item.subtitle, imageURL: item.imageURL)
        case let .artist(id):
            .init(id: id, kind: .artist, name: item.title, subtitle: item.subtitle, imageURL: item.imageURL)
        default:
            nil
        }
        if let entry { RecentSearchStore.shared.record(entry) }
    }

    /// The content region — the detail column of the single, stable two-column
    /// NavigationSplitView. The 2- vs 3-column variation happens *here* (a single
    /// section view, or a list + detail HSplitView), so the sidebar column is never
    /// recreated and keeps its width across every section switch. The now-playing bar
    /// is overlaid here too, so it centers over this region (column 2, or columns
    /// 2+3) the way Apple Music does — no sidebar-width math.
    private var contentRegion: some View {
        contentRouter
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

    private var searchPrompt: LocalizedStringResource {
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
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        // What the panel lists before anything is typed: a search is repeated far more often than
        // a page opened out of one is reopened.
        RecentSearchStore.shared.recordQuery(query)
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
            // The panel hangs over the page for as long as the field is being typed into, and
            // Enter has just opened the results it would otherwise cover.
            endToolbarSearchFieldEditing()
        }
    }

    /// Whether the field's suggestions hang below it: while Spotify's search is the field's job
    /// and the field has the focus.
    ///
    /// **Not while a search is on the page.** A submitted search keeps its words in the field and
    /// its results on the page, and the panel hanging over them for as long as the section was
    /// open — it used to, until a click elsewhere ended the editing — covered the list it had
    /// just found.
    private var showsSuggestions: Bool {
        searchFieldRole == .spotify
            && isSearchFieldEditing
            && searchText.count >= 2
    }

    /// Searches Spotify for what is in the field, once the typing pauses — a request per
    /// keystroke would be a request per keystroke.
    private func scheduleSuggestionSearch(_ query: String) {
        suggestionTask?.cancel()
        guard query.count >= 2 else { return }

        suggestionTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, searchFieldRole == .spotify, searchText == query else { return }
            await session.searchService.search(query: query, remember: false)
            guard !Task.isCancelled, searchText == query else { return }
            RecentSearchStore.shared.recordQuery(query)
        }
    }

    private func handleSearchTextChange(_ newValue: String) {
        scheduleSuggestionSearch(newValue)

        guard newValue.isEmpty else { return }
        session.searchService.clearFailure()

        if navigationCoordinator.displayedSearchQuery != nil {
            navigationCoordinator.showSearchHome()
        }
    }

    /// Takes the query the page shows into the field, without the swap counting as typing.
    private func adoptDisplayedQuery(_ query: String?) {
        // A search that finishes while a playlist borrows the field is what the field shows on
        // the way back, not what it shows now.
        if searchFieldRole == .playlist {
            if let query {
                stashedSearchText = query
            }
            return
        }

        if let query {
            if query != searchText {
                replaceSearchText(query)
            }
        } else if navigationCoordinator.selectedNavigationItem == .searchResults {
            replaceSearchText("")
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

        case .stats:
            {
                await session.statsService.refresh()
            }

        case .searchResults, .queue, .speakers, .profile, nil:
            nil
        }
    }
}
