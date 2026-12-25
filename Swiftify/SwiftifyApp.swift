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
            focusSearchField(onClickOf: event)
            endSearchEditing(onClickOf: event)
            return event
        }

        // The widget asks this listener what plays, and sends its buttons through it. Not while
        // hosting the tests, which run beside the developer's own copy and would fight over the
        // port.
        if !SwiftifyApp.hostsUnitTests {
            WidgetBridgeServer.shared.start()
            IntegrationCoordinator.shared.start()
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
    /// Spotify Connect. Two seconds at most, since a PutState on a dead network waits fifteen.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        IntegrationCoordinator.shared.stop()
        Task {
            await LibrespotClient.shared.shutdown()
            allowTermination()
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            allowTermination()
        }
        return .terminateLater
    }

    func applicationWillTerminate(_: Notification) {
        IntegrationCoordinator.shared.stop()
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
    @AppStorage(ThemeChoice.storageKey) private var themeChoice: ThemeChoice = .defaultChoice
    @AppStorage(ThemeCSSParser.storageKey) private var customCSS = ""
    /// What System resolves to, so `.preferredColorScheme` never gets `nil` (see `SystemScheme`).
    @State private var systemScheme = SystemScheme()

    /// The scheme both scenes are given: the chosen one, or the system's own under System.
    private var colorScheme: ColorScheme {
        appearanceMode.colorScheme ?? systemScheme.colorScheme
    }

    /// The chosen palette with its custom accent and CSS override applied. Resolved here so
    /// every scene receives the same concrete theme through the environment.
    private var theme: AppTheme {
        .resolve(choice: themeChoice, accentChoice: accent, css: customCSS, colorScheme: colorScheme)
    }

    /// A theme may ask for a scheme of its own (High Contrast asks for dark); otherwise the
    /// appearance choice is untouched.
    private var themedColorScheme: ColorScheme {
        theme.preferredScheme.colorScheme ?? colorScheme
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
                    // here.
                    .frame(minWidth: 980, minHeight: 560)
            }
        }
        .windowResizability(.automatic)
        // Traffic lights over the content, no titlebar band: the window's own chrome is the
        // sidebar and the floating toolbar, as Music's.
        .windowStyle(.hiddenTitleBar)
        .commands {
            SidebarCommands()
            SwiftifyCommands(sessions: auth?.sessions, windowState: windowState)
        }

        Settings {
            PreferencesView(sessions: auth?.sessions, auth: auth)
                .preferredColorScheme(themedColorScheme)
                .tint(theme.accent.color)
                .environment(\.appAccent, theme.accent.color)
                .environment(\.appTheme, theme)
        }
        .defaultSize(width: 760, height: 640)

        MenuBarExtra("Swiftify", systemImage: "music.note") {
            MenuBarPlayerView()
                .environment(PlayerModel.shared)
                .environment(PlaybackViewModel.shared)
                .preferredColorScheme(themedColorScheme)
                .tint(theme.accent.color)
                .environment(\.appAccent, theme.accent.color)
                .environment(\.appTheme, theme)
        }
        .menuBarExtraStyle(.window)
    }

    private func mainWindow(auth: AuthViewModel) -> some View {
        ContentView()
            .environment(windowState)
            // Speakers and the play alert offer the grant again, and it is this view model that
            // runs it.
            .environment(auth)
            .environment(PlayerModel.shared)
            // Here rather than in `LoggedInView`, which reads it itself and so cannot be the one
            // to inject it. It lives as long as the process, like the player model.
            .environment(PlaybackViewModel.shared)
            .preferredColorScheme(themedColorScheme)
            // One theme, tint and typeface for the whole app, set where every window inherits them.
            .tint(theme.accent.color)
            .environment(\.appAccent, theme.accent.color)
            .environment(\.appTheme, theme)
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

        // The View menu, as in Music.
        CommandGroup(after: .sidebar) {
            Toggle("inspector.title", isOn: Bindable(windowState).isInspectorPresented)
                .keyboardShortcut(AppShortcut.inspector)
                .disabled(navigationCoordinator == nil)

            Button("inspector.lyrics") {
                windowState.showLyrics()
            }
            .keyboardShortcut(AppShortcut.lyrics)
            .disabled(navigationCoordinator == nil)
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

/// Focuses the window's search field, as ⌘F and the search page's own appearance do.
@MainActor
func focusToolbarSearchField() {
    let windows = NSApp.windows.sorted { $0.isKeyWindow && !$1.isKeyWindow }
    for window in windows where window.isVisible {
        guard let field = firstSearchField(in: window.contentView?.superview ?? window.contentView) else {
            continue
        }
        window.makeFirstResponder(field)
        return
    }
}


/// Ends the search field's editing from the app's side, as a click elsewhere does. The field
/// keeps the focus through a section change — it is not part of the page — so opening another
/// section would otherwise leave the suggestions hanging over it and Space typing into it.
@MainActor
func endToolbarSearchFieldEditing() {
    for window in NSApp.windows where window.isVisible {
        guard let field = (window.firstResponder as? NSText)?.delegate as? NSSearchField else { continue }
        window.endEditing(for: field)
        window.makeFirstResponder(window)
        NotificationCenter.default.post(name: .toolbarSearchFieldEditingEnded, object: nil)
        return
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

        // Both rectangles in window coordinates, origin bottom-left: the field's, and the
        // SwiftUI content's — which is the whole window, under the transparent title bar, and
        // not `contentLayoutRect`, whose top is the title bar's leading edge, above it.
        let contentRect = content.convert(content.bounds, to: nil)
        let fieldRect = field.convert(field.bounds, to: nil)
        return SearchFieldPlacement(
            x: fieldRect.minX - contentRect.minX,
            width: fieldRect.width,
            bottom: contentRect.maxY - fieldRect.minY,
        )
    }
    return nil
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

/// A click in the toolbar's search field. The toolbar keeps the first one, so the field only
/// began editing on the second — a double-click. This focuses it on the first and shows the
/// history under an empty field.
func focusSearchField(onClickOf event: NSEvent) {
    guard event.type == .leftMouseDown,
          let window = event.window,
          let field = firstSearchField(in: window.contentView?.superview ?? window.contentView),
          field.bounds.contains(field.convert(event.locationInWindow, from: nil))
    else { return }
    if (window.firstResponder as? NSText)?.delegate !== field {
        window.makeFirstResponder(field)
    }
    // After the click is delivered. The toolbar handles the first click itself and resigns
    // the field before the panel can appear; the next turn is what a double-click's second
    // click was doing by accident.
    DispatchQueue.main.async {
        (field as? OmniSearchField)?.onFocus?(true)
    }
}

/// Ends the search field's editing on a click anywhere else in its window.
///
/// SwiftUI's lists and grids take no focus when clicked, so once the toolbar's field had it, from
/// a click or ⌘F, it kept it: Space typed into the field and never reached the Playback menu's
/// Play/Pause. In an AppKit window, the list clicked on would have taken the focus.
func endSearchEditing(onClickOf event: NSEvent) {
    guard !searchPanelHovered else { return }
    // A click on the panel belongs to the panel: ending the editing there took the panel away
    // before the row under the pointer could be picked.
    guard let window = event.window ?? NSApp.keyWindow,
          let field = (window.firstResponder as? NSText)?.delegate as? NSSearchField,
          !field.bounds.contains(field.convert(event.locationInWindow, from: nil))
    else { return }
    // `makeFirstResponder(nil)` alone leaves the field editor in place in a SwiftUI-hosted
    // window: end the editing on the field itself first, then give focus back to the window.
    window.endEditing(for: field)
    window.makeFirstResponder(window)
    NotificationCenter.default.post(name: .toolbarSearchFieldEditingEnded, object: nil)
}

func firstSearchField(in view: NSView?) -> NSSearchField? {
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
