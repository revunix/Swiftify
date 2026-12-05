//
//  SwiftifyApp.swift
//  Swiftify
//
//  Created by Ralph von der Heyden on 30.12.25.
//

import AppKit
import SwiftUI

// MARK: - Focused Values for Menu Commands

struct FocusedNavigationCoordinator: FocusedValueKey {
    typealias Value = NavigationCoordinator
}

struct FocusedHomeService: FocusedValueKey {
    typealias Value = HomeService
}

extension FocusedValues {
    /// The key window's navigation, for the Navigate menu's sections and history.
    var navigationCoordinator: NavigationCoordinator? {
        get { self[FocusedNavigationCoordinator.self] }
        set { self[FocusedNavigationCoordinator.self] = newValue }
    }

    var homeService: HomeService? {
        get { self[FocusedHomeService.self] }
        set { self[FocusedHomeService.self] = newValue }
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var allowedTermination = false

    func applicationDidFinishLaunching(_: Notification) {
        _ = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            endSearchEditing(onClickOf: event)
            return event
        }

        #if DEBUG
            // Lets a UI check land on a named Settings pane without clicking through the
            // sidebar, which UI tests cannot do without accessibility access.
            if ProcessInfo.processInfo.environment["SPOTIFLY_DEBUG_SETTINGS"] != nil {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    NSApp.activate(ignoringOtherApps: true)
                    // The app menu's own item, rather than `sendAction:`, which SwiftUI answers
                    // without bringing the Settings scene up.
                    guard let menu = NSApp.mainMenu?.items.first?.submenu,
                          let index = menu.items.firstIndex(where: {
                              $0.action == Selector(("showSettingsWindow:"))
                          })
                    else {
                        debugLog("AppDelegate", "SPOTIFLY_DEBUG_SETTINGS found no Settings menu item")
                        return
                    }
                    menu.performActionForItem(at: index)
                    debugLog("AppDelegate", "SPOTIFLY_DEBUG_SETTINGS opened Settings")
                }
            }
        #endif
    }

    /// Holds the quit until the session has shut down, whose disconnect takes its device off
    /// Spotify Connect, and Soloist, which plays for this Mac, has left it too: its process
    /// ends with the app's. Two seconds at most, since a PutState on a dead network waits
    /// fifteen.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        Task {
            async let soloist: Void = SoloistEngine.shared.stop()
            await LibrespotClient.shared.shutdown()
            await soloist
            allowTermination()
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            allowTermination()
        }
        return .terminateLater
    }

    private func allowTermination() {
        guard !allowedTermination else { return }
        allowedTermination = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }
}

// MARK: - App

@main
struct SwiftifyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var windowState = WindowState()
    /// Sign-in, and with it the signed-in account's store and services, which a closed window
    /// does not take with it (`LoggedInSession`). None in the unit-test host, where its grant
    /// would sign the developer in, and a test's revocation could sign them out.
    @State private var auth: AuthViewModel?
    @AppStorage(AppearanceMode.storageKey) private var appearanceMode: AppearanceMode = .system
    @AppStorage(AccentChoice.storageKey) private var accent: AccentChoice = .system
    @AppStorage(AppFontDesign.storageKey) private var typeface: AppFontDesign = .system
    /// What System resolves to, so `.preferredColorScheme` never gets `nil` (see `SystemScheme`).
    @State private var systemScheme = SystemScheme()

    /// The scheme both scenes are given: the chosen one, or the system's own under System.
    private var colorScheme: ColorScheme {
        appearanceMode.colorScheme ?? systemScheme.colorScheme
    }

    init() {
        // Before anything reads what the first launch outside the App Sandbox finds in the old
        // container. `auth` is built after it for that reason. The keychain copy of the
        // built-in player's stored login goes with it, once. Not when hosting the tests,
        // which must not move or delete the developer's data.
        if !Self.hostsUnitTests {
            ContainerMigration.runOnce()
            KeychainManager.clearStoredLoginOnce()
        }
        _auth = State(initialValue: Self.hostsUnitTests ? nil : AuthViewModel())

        // Set activation policy to regular to support media keys
        NSApplication.shared.setActivationPolicy(.regular)

        // Nothing reads the dashboard grant any more; this is where the last copy of it on an
        // upgraded machine gets thrown away.
        KeychainManager.purgeDashboardGrant()
    }

    /// Hosting the unit tests (`TEST_HOST`), the app finds the developer's grant and Connect
    /// device id, so its content would sign in and register as the Debug app the
    /// developer has open. The tests need the app's code, not its window, nor the wake's rebuild
    /// in `PlaybackViewModel`, which a test that reaches the shared instance would set up.
    static let hostsUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if let auth {
                mainWindow(auth: auth)
                    // Music's window cannot be pulled narrower than its three columns; the same
                    // here, except for the mini player, which is a window of its own.
                    .frame(
                        minWidth: windowState.isMiniPlayerMode ? 0 : 980,
                        minHeight: windowState.isMiniPlayerMode ? 0 : 560,
                    )
            }
        }
        .windowResizability(windowState.isMiniPlayerMode ? .contentSize : .automatic)
        // Traffic lights over the content, no titlebar band: the window's own chrome is the
        // sidebar and the floating toolbar, as Music's.
        .windowStyle(.hiddenTitleBar)
        .commands {
            // "Show/Hide Sidebar", ⌃⌘S, in the View menu.
            SidebarCommands()
            SwiftifyCommands(sessions: auth?.sessions, windowState: windowState)
        }

        Settings {
            PreferencesView(sessions: auth?.sessions, auth: auth)
                .preferredColorScheme(colorScheme)
                .tint(accent.color)
                .environment(\.appAccent, accent.color)
        }
        .defaultSize(width: 760, height: 640)


    }

    private func mainWindow(auth: AuthViewModel) -> some View {
        ContentView()
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { notification in
                windowState.exitMiniPlayerMode(window: notification.object as? NSWindow)
            }
            .environment(windowState)
            // Speakers and the play alert offer the grant again, and it is this view model that
            // runs it.
            .environment(auth)
            .environment(PlayerModel.shared)
            // Here rather than in `LoggedInView`, which reads it itself and so cannot be the one
            // to inject it. It lives as long as the process, like the player model.
            .environment(PlaybackViewModel.shared)
            .preferredColorScheme(colorScheme)
            // One tint and one typeface for the whole app, set where every window inherits them.
            .tint(accent.color)
            .environment(\.appAccent, accent.color)
            .fontDesign(typeface.design)
            .onChange(of: appearanceMode, initial: true) { _, mode in
                mode.apply()
                systemScheme.follow()
            }
            // The window that is open takes any `de.rvdh.swiftify://` URL, such as the
            // sign-in page's link back to the app. Unclaimed, each one opened a second
            // main window with its own services.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }
}

// MARK: - Menu Commands

struct SwiftifyCommands: Commands {
    /// Nil in the unit-test host.
    let sessions: LoggedInSessions?
    let windowState: WindowState
    @FocusedValue(\.navigationCoordinator) var navigationCoordinator
    @FocusedValue(\.homeService) var homeService

    private var playbackViewModel: PlaybackViewModel {
        PlaybackViewModel.shared
    }

    var body: some Commands {
        // Replace default New Window command
        CommandGroup(replacing: .newItem) {}

        // "Check for Updates…", under About, where a Mac app keeps it. Left out of the
        // unit-test host, which builds these commands too but must not reach the network.
        CommandGroup(after: .appInfo) {
            if !SwiftifyApp.hostsUnitTests {
                CheckForUpdatesView(updater: UpdaterModel.shared)
            }
        }

        // The View menu, as in Music. Only a signed-in window has a player to shrink to.
        CommandGroup(after: .sidebar) {
            Toggle("mini_player.menu", isOn: Binding(
                get: { windowState.isMiniPlayerMode },
                set: { _ in windowState.toggleMiniPlayerMode() },
            ))
            .keyboardShortcut(AppShortcut.miniPlayer)
            .disabled(navigationCoordinator == nil && !windowState.isMiniPlayerMode)

            Toggle("inspector.title", isOn: Bindable(windowState).isInspectorPresented)
                .keyboardShortcut(AppShortcut.inspector)
                .disabled(navigationCoordinator == nil || windowState.isMiniPlayerMode)

            Button("inspector.lyrics") {
                windowState.showLyrics()
            }
            .keyboardShortcut(AppShortcut.lyrics)
            .disabled(navigationCoordinator == nil || windowState.isMiniPlayerMode)
        }

        // Playback menu
        CommandMenu("menu.playback") {
            Button("menu.play_pause") {
                if playbackViewModel.isPlaying {
                    playbackViewModel.pause()
                } else {
                    playbackViewModel.resume()
                }
            }
            .keyboardShortcut(AppShortcut.playPause)

            Button("menu.next_track") {
                playbackViewModel.next()
            }
            .keyboardShortcut(AppShortcut.nextTrack)

            Button("menu.previous_track") {
                playbackViewModel.previous()
            }
            .keyboardShortcut(AppShortcut.previousTrack)

            Divider()

            VolumeMenuItems(playbackViewModel: playbackViewModel)

            Divider()

            Button("menu.like_track") {
                Task {
                    await playbackViewModel.toggleCurrentTrackFavorite()
                }
            }
            .keyboardShortcut(AppShortcut.likeTrack)
        }

        // Navigation menu
        CommandMenu("menu.navigate") {
            NavigationHistoryMenuItems(coordinator: navigationCoordinator)

            Divider()

            Button("menu.favorites") {
                navigationCoordinator?.selectNavigationItem(.favorites)
            }
            .keyboardShortcut(AppShortcut.favorites)
            .disabled(navigationCoordinator == nil)

            Button("menu.playlists") {
                navigationCoordinator?.selectNavigationItem(.playlists)
            }
            .keyboardShortcut(AppShortcut.playlists)
            .disabled(navigationCoordinator == nil)

            Button("menu.albums") {
                navigationCoordinator?.selectNavigationItem(.albums)
            }
            .keyboardShortcut(AppShortcut.albums)
            .disabled(navigationCoordinator == nil)

            .disabled(navigationCoordinator == nil)

            Divider()

            Button("menu.search") {
                focusToolbarSearchField()
            }
            .keyboardShortcut(AppShortcut.search)

            Button("menu.refresh") {
                guard let homeService else { return }
                Task {
                    await homeService.refresh()
                }
            }
            .keyboardShortcut(AppShortcut.refresh)
            // Greyed where there is nothing to act on, as at the login screen or with Settings
            // key, rather than enabled and doing nothing.
            .disabled(homeService == nil)
        }

        #if DEBUG
            // Developer tools, in English only: titles passed as `String` are not looked up as
            // localization keys.
            CommandMenu("Debug" as String) {
                Button("Dump Store to Clipboard" as String) {
                    sessions?.current?.store.debugDumpJSON()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                // The grant's own token, which is what every request now carries. Paste it
                // into a curl and you are the app.
                Button("Copy Access Token" as String) {
                    Task {
                        guard let token = try? await KeymasterSession.shared.accessToken() else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(token, forType: .string)
                    }
                }
            }
        #endif
    }
}

/// ⌘↑ and ⌘↓, ten points of the volume the bar's slider moves, greyed as the slider is while the
/// device playing controls its own. A view of its own, for the reason the history items below
/// are: so it follows the device as it changes.
private struct VolumeMenuItems: View {
    let playbackViewModel: PlaybackViewModel

    var body: some View {
        Button("menu.volume_up") {
            playbackViewModel.stepVolume(by: 0.1)
        }
        .keyboardShortcut(AppShortcut.volumeUp)
        .disabled(playbackViewModel.sliderRefused)

        Button("menu.volume_down") {
            playbackViewModel.stepVolume(by: -0.1)
        }
        .keyboardShortcut(AppShortcut.volumeDown)
        .disabled(playbackViewModel.sliderRefused)
    }
}

/// The history the toolbar's arrows step through, under the shortcuts Safari, Finder and Music
/// use for it; ⌘← and ⌘→ are Previous and Next track.
///
/// A view of its own, so its body follows the coordinator as it moves: the menu's own body is
/// drawn again only when a focused value changes, and the coordinator stays the same object.
private struct NavigationHistoryMenuItems: View {
    let coordinator: NavigationCoordinator?

    var body: some View {
        Button("nav.back") {
            coordinator?.navigateBackward()
        }
        .keyboardShortcut(AppShortcut.back)
        .disabled(coordinator?.canNavigateBackward != true)

        Button("nav.forward") {
            coordinator?.navigateForward()
        }
        .keyboardShortcut(AppShortcut.forward)
        .disabled(coordinator?.canNavigateForward != true)
    }
}

// MARK: - Search Field Focus

/// Focuses the toolbar's always-visible `.searchable` field. SwiftUI offers no API
/// to focus an always-visible search field, so we make the underlying NSSearchField
/// the window's first responder. No-op if the field can't be found.
@MainActor
func focusToolbarSearchField() {
    let windows = NSApp.windows.sorted { $0.isKeyWindow && !$1.isKeyWindow }
    for window in windows where window.isVisible {
        // The toolbar lives in the window frame view, above contentView.
        if let field = firstSearchField(in: window.contentView?.superview ?? window.contentView) {
            window.makeFirstResponder(field)
            return
        }
    }
}

/// Makes the toolbar's search field a fixed width.
///
/// SwiftUI's `.searchable` offers no width — its field takes whatever the toolbar gives it — so
/// the `NSSearchField` the toolbar hosts is constrained instead. Returns whether a field was
/// found, so a caller can retry while the toolbar is still being built.
@discardableResult
@MainActor
func setToolbarSearchFieldWidth(_ width: CGFloat) -> Bool {
    let identifier = "swiftify.search.width"
    let windows = NSApp.windows.sorted { $0.isKeyWindow && !$1.isKeyWindow }

    for window in windows where window.isVisible {
        guard let field = firstSearchField(in: window.contentView?.superview ?? window.contentView) else {
            continue
        }

        // The toolbar item owns the field's width. A constraint alone stays at the item's
        // preferred width, which is what left the gap beside the sidebar.
        if let item = window.toolbar?.items.first(where: isSearchToolbarItem) {
            if let searchItem = item as? NSSearchToolbarItem {
                searchItem.preferredWidthForSearchField = width
            } else if item.responds(to: Selector(("setPreferredWidthForSearchField:"))) {
                item.setValue(width, forKey: "preferredWidthForSearchField")
            }
            item.minSize.width = width
            item.maxSize.width = width
        }

        if let existing = field.constraints.first(where: { $0.identifier == identifier }) {
            existing.constant = width
            return true
        }

        field.translatesAutoresizingMaskIntoConstraints = false
        let constraint = field.widthAnchor.constraint(equalToConstant: width)
        constraint.identifier = identifier
        constraint.priority = .required
        constraint.isActive = true
        return true
    }

    return false
}

/// SwiftUI keeps the playlist controls in the leading cluster, and puts them back there
/// after any reorder. They are moved to sit against the search field, and again whenever
/// SwiftUI rebuilds the toolbar.
@discardableResult
@MainActor
func movePlaylistControlsBesideSearch() -> Bool {
    guard !isReorderingPlaylistToolbar else { return false }
    for window in NSApp.windows where window.isVisible {
        guard let toolbar = window.toolbar else { continue }
        let items = toolbar.items
        guard let searchIndex = items.firstIndex(where: isSearchToolbarItem) else { continue }
        let controlIndices = items.indices.filter {
            items[$0].itemIdentifier.rawValue.hasPrefix("playlist.toolbar.") || isPlaylistControlItem(items[$0])
        }
        guard !controlIndices.isEmpty else { continue }

        let beside = (searchIndex - controlIndices.count) ..< searchIndex
        bindToolbarSeparatorToSidebar(in: window)
        if Array(beside) == controlIndices { return true }

        isReorderingPlaylistToolbar = true
        let identifiers = controlIndices.map { items[$0].itemIdentifier }
        for index in controlIndices.reversed() {
            toolbar.removeItem(at: index)
        }
        guard let insertion = toolbar.items.firstIndex(where: isSearchToolbarItem) else {
            isReorderingPlaylistToolbar = false
            return false
        }
        for (offset, identifier) in identifiers.enumerated() {
            toolbar.insertItem(withItemIdentifier: identifier, at: insertion + offset)
        }
        isReorderingPlaylistToolbar = false
        return true
    }
    return false
}

private var isReorderingPlaylistToolbar = false
private var playlistToolbarOrderObserver: NSObjectProtocol?

/// SwiftUI rebuilds the toolbar and drops the controls back to the leading edge. Put them
/// against the search field again on that rebuild.
@MainActor
func watchPlaylistToolbarOrder() {
    guard playlistToolbarOrderObserver == nil else { return }
    playlistToolbarOrderObserver = NotificationCenter.default.addObserver(
        forName: Notification.Name("NSToolbarDidRemoveItemNotification"),
        object: nil,
        queue: .main,
    ) { _ in
        Task { @MainActor in
            movePlaylistControlsBesideSearch()
        }
    }
}

/// The sidebar's toolbar material stops at the split-view divider. After a reorder the
/// tracking separator can sit on the playlist controls instead, so the sidebar colour runs
/// into that capsule. Bind it back to the sidebar divider.
@MainActor
func bindToolbarSeparatorToSidebar(in window: NSWindow? = nil) {
    let windows = window.map { [$0] } ?? NSApp.windows.filter(\.isVisible)
    for window in windows {
        guard let toolbar = window.toolbar,
              let separator = toolbar.items.compactMap({ $0 as? NSTrackingSeparatorToolbarItem }).first,
              let split = verticalSplitView(in: window.contentView)
        else { continue }
        if separator.splitView !== split || separator.dividerIndex != 0 {
            separator.splitView = split
            separator.dividerIndex = 0
        }
    }
}

/// Search width that leaves the same gap between the sidebar and the playlist controls as
/// between the search field and the window's trailing edge.
@MainActor
func searchFieldWidthClearOfSidebar(preferred: CGFloat = 300) -> CGFloat {
    let fallbackCluster: CGFloat = 148
    for window in NSApp.windows where window.isVisible {
        guard let content = window.contentView,
              let field = firstSearchField(in: window.contentView?.superview ?? content)
        else { continue }
        let contentFrame = content.convert(content.bounds, to: nil)
        let fieldFrame = field.convert(field.bounds, to: nil)
        let rightGap = min(80, max(8, contentFrame.maxX - fieldFrame.maxX))
        guard let sidebarRight = sidebarEdge(in: window) else { return preferred }
        let cluster = playlistControlWidth(in: window.toolbar) ?? fallbackCluster
        let width = contentFrame.maxX - sidebarRight - cluster - rightGap - rightGap
        return max(preferred, width)
    }
    return preferred
}

/// Where the toolbar's search field sits inside the window's content, in the top-left
/// coordinates a SwiftUI overlay uses: its leading edge, its width, and how far its bottom edge
/// is from the content's top.
struct SearchFieldPlacement: Equatable {
    var x: CGFloat
    var width: CGFloat
    var bottom: CGFloat
}

func searchFieldPlacementInContent() -> SearchFieldPlacement? {
    for window in NSApp.windows where window.isVisible {
        guard let content = window.contentView,
              let field = firstSearchField(in: window.contentView?.superview ?? content)
        else { continue }

        // The content layout rect is the window's area under the title bar, which is what the
        // SwiftUI content is laid out in; both are in window coordinates, origin bottom-left.
        let layout = window.contentLayoutRect
        let fieldRect = field.convert(field.bounds, to: nil)
        return SearchFieldPlacement(
            x: fieldRect.minX - layout.minX,
            width: fieldRect.width,
            bottom: layout.maxY - fieldRect.minY,
        )
    }
    return nil
}

/// The sidebar's trailing edge in window coordinates: the narrow leading column, not the
/// full-width container that is the split view's first subview.
private func sidebarEdge(in window: NSWindow) -> CGFloat? {
    guard let split = verticalSplitView(in: window.contentView) else { return nil }
    // The first subview is a full-width container. The sidebar is the narrow column at the
    // leading edge.
    let sidebar = split.subviews
        .filter { view in
            let width = view.frame.width
            return width > 80 && width < split.bounds.width * 0.55 && view.frame.minX < 80
        }
        .min { $0.frame.minX < $1.frame.minX }
    guard let sidebar, !split.isSubviewCollapsed(sidebar) else { return nil }
    return sidebar.convert(sidebar.bounds, to: nil).maxX
}


private func playlistControlWidth(in toolbar: NSToolbar?) -> CGFloat? {
    guard let toolbar else { return nil }
    let items = toolbar.items.filter { $0.itemIdentifier.rawValue.hasPrefix("playlist.toolbar.") }
    guard !items.isEmpty else { return nil }
    let measured = items.compactMap { item -> CGFloat? in
        let width = item.view?.bounds.width ?? 0
        return width > 0 ? width : nil
    }
    if measured.count == items.count { return measured.reduce(0, +) }
    return 148
}

private func verticalSplitView(in view: NSView?) -> NSSplitView? {
    guard let view else { return nil }
    if let split = view as? NSSplitView, split.isVertical, split.subviews.count >= 2 {
        return split
    }
    for subview in view.subviews {
        if let found = verticalSplitView(in: subview) { return found }
    }
    return nil
}

private func isSearchToolbarItem(_ item: NSToolbarItem) -> Bool {
    item is NSSearchToolbarItem || firstSearchField(in: item.view) != nil
}

private func isPlaylistControlItem(_ item: NSToolbarItem) -> Bool {
    viewContainsMarker(item.view, "playlist.toolbar.")
}

private func viewContainsMarker(_ view: NSView?, _ prefix: String) -> Bool {
    guard let view else { return false }
    if view.accessibilityIdentifier().hasPrefix(prefix) { return true }
    return view.subviews.contains { viewContainsMarker($0, prefix) }
}

/// Ends the search field's editing on a click anywhere else in its window.
///
/// SwiftUI's lists and grids take no focus when clicked, so once the toolbar's field had it, from
/// a click or ⌘F, it kept it: Space typed into the field and never reached the Playback menu's
/// Play/Pause. In an AppKit window, the list clicked on would have taken the focus.
func endSearchEditing(onClickOf event: NSEvent) {
    guard let window = event.window,
          let field = (window.firstResponder as? NSText)?.delegate as? NSSearchField,
          !field.bounds.contains(field.convert(event.locationInWindow, from: nil))
    else { return }
    window.makeFirstResponder(nil)
}

private func firstSearchField(in view: NSView?) -> NSSearchField? {
    guard let view else { return nil }
    if let field = view as? NSSearchField {
        return field
    }
    for subview in view.subviews {
        if let field = firstSearchField(in: subview) {
            return field
        }
    }
    return nil
}
