//
//  SearchSuggestionsPanel.swift
//  Swiftify
//
//  What hangs under the toolbar's search field while it is being typed into: an omni
//  search. Recent searches while the field is empty; songs, artists, albums and playlists
//  as the words come in — from what this Mac already holds, then from Spotify.
//

import AppKit
import SwiftUI

/// One row under the search field: a search made before, the words being typed, or a page
/// Spotify found for them.
///
/// **The rows are a plain value, not a view.** The field's arrow keys move a mark down them, and
/// that mark is an index into the same list the panel draws — so the list is built where both can
/// see it, from what the panel already knows.
struct SearchPanelItem: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Words searched for before, from the app's own history.
        case query(String)
        /// The words in the field, as a search of their own.
        case search(String)
        case artist(String)
        case playlist(String)
        case album(String)
        case track(String)
    }

    let kind: Kind
    let title: String
    var subtitle: String?
    var imageURL: URL?
    var circular = false

    var id: String {
        switch kind {
        case let .query(text): "query:\(text)"
        case let .search(text): "search:\(text)"
        case let .artist(id): "artist:\(id)"
        case let .playlist(id): "playlist:\(id)"
        case let .album(id): "album:\(id)"
        case let .track(id): "track:\(id)"
        }
    }

    /// The words this row searches for; nil for a page it opens.
    var query: String? {
        switch kind {
        case let .query(text), let .search(text): text
        case .artist, .playlist, .album, .track: nil
        }
    }
}

/// The rows the panel lists, in the order the field's arrow keys walk them.
///
/// **Empty field: what was searched, then what was opened.** A search is repeated more often
/// than a page is reopened, and both are the app's own to keep.
///
/// **A query: every kind, songs first.** The field's prompt promises songs, artists, albums
/// and playlists. What this Mac already holds is listed at once; Spotify's answer for the same
/// words replaces it, a few of each kind, and the rest are a search away.
@MainActor
enum SearchPanel {
    /// How many of each kind the panel lists. The results page has the rest.
    static let limit = 2
    /// The search itself plus two of each kind, which is also the cap on an empty field.
    static let shown = 9

    static func items(
        query: String,
        store: AppStore,
        recents: [String],
        recentPages: [RecentSearchStore.Entry] = [],
    ) -> [SearchPanelItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let history = recents.map { SearchPanelItem(kind: .query($0), title: $0) }
                + recentPages.map(item(for:))
            return Array(history.prefix(shown))
        }

        let results = store.searchResults(for: trimmed)
        return [SearchPanelItem(kind: .search(trimmed), title: trimmed)]
            + tracks(query: trimmed, results: results, store: store)
            + artists(query: trimmed, results: results, store: store)
            + albums(query: trimmed, results: results, store: store)
            + playlists(query: trimmed, results: results, store: store)
    }

    private static func item(for entry: RecentSearchStore.Entry) -> SearchPanelItem {
        switch entry.kind {
        case .artist:
            .init(
                kind: .artist(entry.id),
                title: entry.name,
                subtitle: entry.subtitle,
                imageURL: entry.imageURL,
                circular: true,
            )
        case .album:
            .init(kind: .album(entry.id), title: entry.name, subtitle: entry.subtitle, imageURL: entry.imageURL)
        case .playlist:
            .init(kind: .playlist(entry.id), title: entry.name, subtitle: entry.subtitle, imageURL: entry.imageURL)
        }
    }

    private static func tracks(query: String, results: SearchResults?, store: AppStore) -> [SearchPanelItem] {
        merged(
            primary: results?.trackIds.prefix(limit).compactMap { store.tracks[$0] }.map(trackItem) ?? [],
            extra: localMatches(store.tracks.values, query: query, fields: { [$0.name, $0.artistName] }, make: trackItem),
        )
    }

    private static func artists(query: String, results: SearchResults?, store: AppStore) -> [SearchPanelItem] {
        merged(
            primary: results?.artistIds.prefix(limit).compactMap { store.artists[$0] }.map(artistItem) ?? [],
            extra: localMatches(store.artists.values, query: query, fields: { [$0.name] }, make: artistItem),
        )
    }

    private static func albums(query: String, results: SearchResults?, store: AppStore) -> [SearchPanelItem] {
        merged(
            primary: results?.albumIds.prefix(limit).compactMap { store.albums[$0] }.map(albumItem) ?? [],
            extra: localMatches(store.albums.values, query: query, fields: { [$0.name, $0.artistName] }, make: albumItem),
        )
    }

    private static func playlists(query: String, results: SearchResults?, store: AppStore) -> [SearchPanelItem] {
        merged(
            primary: results?.playlistIds.prefix(limit).compactMap { store.playlists[$0] }.map(playlistItem) ?? [],
            extra: localMatches(store.playlists.values, query: query, fields: { [$0.name] }, make: playlistItem),
        )
    }

    private static func trackItem(_ track: Track) -> SearchPanelItem {
        .init(kind: .track(track.id), title: track.name, subtitle: track.artistName, imageURL: track.images.mediumURL)
    }

    private static func artistItem(_ artist: Artist) -> SearchPanelItem {
        .init(
            kind: .artist(artist.id),
            title: artist.name,
            subtitle: String(localized: "search.scope.artists"),
            imageURL: artist.images.mediumURL,
            circular: true,
        )
    }

    private static func albumItem(_ album: Album) -> SearchPanelItem {
        .init(kind: .album(album.id), title: album.name, subtitle: album.artistName, imageURL: album.images.mediumURL)
    }

    private static func playlistItem(_ playlist: Playlist) -> SearchPanelItem {
        .init(
            kind: .playlist(playlist.id),
            title: playlist.name,
            subtitle: String(localized: "search.scope.playlists"),
            imageURL: playlist.images.mediumURL,
        )
    }

    /// Spotify's ranking first, then a match this Mac already holds, without listing either twice.
    private static func merged(primary: [SearchPanelItem], extra: [SearchPanelItem]) -> [SearchPanelItem] {
        var items = Array(primary.prefix(limit))
        var seen = Set(items.map(\.id))
        for item in extra where items.count < limit && seen.insert(item.id).inserted {
            items.append(item)
        }
        return items
    }

    /// The first `limit` values whose name matches, so a keystroke does not walk a whole library
    /// once it has a screenful. Dictionary order is enough: Spotify's ranking replaces it.
    private static func localMatches<T>(
        _ values: some Collection<T>,
        query: String,
        fields: (T) -> [String],
        make: (T) -> SearchPanelItem,
    ) -> [SearchPanelItem] {
        var items: [SearchPanelItem] = []
        for value in values {
            guard fields(value).contains(where: { $0.localizedStandardContains(query) }) else { continue }
            items.append(make(value))
            if items.count == limit { break }
        }
        return items
    }
}

/// Whether the pointer is over the panel under the search field. The window's click monitor reads
/// it: a click on the panel belongs to the panel, and ending the field's editing there takes the
/// panel away before the row's button gets the click. AppKit reports the hover before the press,
/// and the panel clears it when it goes.
@MainActor
var searchPanelHovered = false

/// The panel under the search field. Songs, artists, albums and playlists: what this Mac
/// already holds, then what Spotify answers with for the same words.
///
/// The marked row is what Return takes, and is drawn as the field's own selection is: the arrow
/// keys move it down and up again, as they do in every other search field on the system.
struct SearchSuggestionsPanel: View {
    let items: [SearchPanelItem]
    let highlight: Int?
    let activate: (SearchPanelItem) -> Void

    @Environment(\.appAccent) private var accent

    /// The row the pointer is over, which is marked as the field's own selection is: with nothing
    /// under the pointer, a menu of rows gives no sign that a row can be picked.
    @State private var hovered: Int?

    /// How many rows the panel draws. Shared with the window, so a kind added to the list
    /// cannot be built and then clipped away.
    private static let shown = SearchPanel.shown

    var body: some View {
        let rows = Array(items.prefix(Self.shown))

        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                Button {
                    activate(item)
                } label: {
                    row(item, isMarked: index == highlight || index == hovered)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering {
                        hovered = index
                    } else if hovered == index {
                        hovered = nil
                    }
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { searchPanelHovered = $0 }
        .onDisappear { searchPanelHovered = false }
    }

    private func row(_ item: SearchPanelItem, isMarked: Bool) -> some View {
        HStack(spacing: 10) {
            symbol(for: item)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .lineLimit(1)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            // The words the field holds, which this row searches for rather than opens.
            if case .search = item.kind {
                Image(systemName: "return")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            isMarked ? AnyShapeStyle(accent.opacity(0.22)) : AnyShapeStyle(.clear),
            in: .rect(cornerRadius: 7),
        )
        .contentShape(.rect(cornerRadius: 7))
    }

    /// The artwork of a page, or the glyph of a search.
    @ViewBuilder
    private func symbol(for item: SearchPanelItem) -> some View {
        switch item.kind {
        case .query:
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
        case .search:
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
        case .artist, .playlist, .album, .track:
            artwork(item)
        }
    }

    @ViewBuilder
    private func artwork(_ item: SearchPanelItem) -> some View {
        let shape = item.circular ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 4))
        if let url = item.imageURL {
            RetryingAsyncImage(url: url, displayPoints: 28) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    shape.fill(.quaternary)
                }
            }
            .frame(width: 28, height: 28)
            .clipShape(shape)
        } else {
            shape.fill(.quaternary).frame(width: 28, height: 28)
        }
    }
}

// MARK: - Arrow keys

/// The arrow keys and Return for the panel under the search field.
///
/// **The panel never has the focus.** The toolbar's `NSSearchField` does, and a SwiftUI view
/// cannot take keys from it: `onKeyPress` reaches the focused view only. A local monitor sees every
/// key press first, as the mouse's back and forward buttons are read (`MouseNavigationButtons`), and
/// lets through everything it does not handle.
struct SearchPanelKeyboard: NSViewRepresentable {
    var onMove: (Int) -> Void
    var onSubmit: () -> Bool

    func makeNSView(context _: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ view: MonitorView, context _: Context) {
        view.onMove = onMove
        view.onSubmit = onSubmit
    }

    final class MonitorView: NSView {
        var onMove: ((Int) -> Void)?
        var onSubmit: (() -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handle(event) ?? event
            }
        }

        /// Only keys typed into the window's own search field are the panel's: a sheet's field, a
        /// menu's shortcut and every other text field keep their own keys.
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window,
                  (window.firstResponder as? NSText)?.delegate is NSSearchField,
                  !event.modifierFlags.contains(.command)
            else { return event }

            switch event.keyCode {
            case 126: // up arrow
                onMove?(-1)
                return nil
            case 125: // down arrow
                onMove?(1)
                return nil
            case 36, 76: // Return, and the keypad's Enter
                return onSubmit?() == true ? nil : event
            default:
                return event
            }
        }

        /// Clicks go to the window's content, never to this view behind it.
        override func hitTest(_: NSPoint) -> NSView? {
            nil
        }
    }
}

// MARK: - The panel's window

/// Owns the panel under the toolbar's search field, as a child window of that field's window.
///
/// **The panel is a window of its own, not a SwiftUI overlay.** As an overlay in the main window
/// it drew its rows, hovered and answered the arrow keys, but a click on a row never reached the
/// row's button: the toolbar that holds the field covers the place the panel hangs in, and takes
/// the click there (2026-12-06). An `NSHostingView` in a borderless, non-activating `NSPanel`
/// receives the press itself, as a menu does, while the field in the main window keeps first
/// responder — so typing and Return stay where they were, and a click on a row is the row's.
@MainActor
final class SearchPanelController {
    static let shared = SearchPanelController()

    private var panel: NSPanel?
    private var hosting: NSHostingView<AnyView>?
    private var focusObserver: NSObjectProtocol?
    /// Ends the field's editing state when the panel is dismissed from outside, so a SwiftUI
    /// update with a stale `isEditing` cannot show it again.
    var onDismiss: (() -> Void)?

    func present(
        items: [SearchPanelItem],
        highlight: Int?,
        isEditing: Bool,
        placement: SearchFieldPlacement?,
        parent: NSWindow?,
        accent: Color,
        activate: @escaping (SearchPanelItem) -> Void,
        onDismiss: @escaping () -> Void,
    ) {
        self.onDismiss = onDismiss

        // A stale update after the app resigned must not bring the panel back.
        guard NSApp.isActive else {
            hide()
            onDismiss()
            return
        }

        guard isEditing, !items.isEmpty, let placement, let parent else {
            hide()
            return
        }

        let panel = panel ?? makePanel()
        let width = max(placement.width, 160)

        guard let content = parent.contentView else {
            hide()
            return
        }
        panel.appearance = parent.appearance

        if let hosting, hosting.superview == nil {
            panel.contentView?.addSubview(hosting)
        }
        hosting?.rootView = AnyView(
            SearchSuggestionsPanel(items: items, highlight: highlight, activate: activate)
                .frame(width: width)
                .environment(\.appAccent, accent)
                .tint(accent),
        )
        let ideal = measuredHeight(width: width)
        // Both rectangles in window coordinates, origin bottom-left, as `SearchFieldPlacement`
        // measured them: the content runs under the title bar, the field's place is from its top.
        let contentRect = content.convert(content.bounds, to: nil)
        let frame = parent.frame
        let fieldBottom = frame.minY + contentRect.maxY - placement.bottom
        let screenMinY = (parent.screen ?? NSScreen.main)?.visibleFrame.minY ?? fieldBottom - ideal
        let available = fieldBottom - screenMinY - 12
        let height = min(ideal, max(available, 80))
        let origin = NSPoint(
            x: frame.minX + contentRect.minX + placement.x,
            y: fieldBottom - height - 6,
        )

        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: false)
        hosting?.frame = NSRect(x: 0, y: 0, width: width, height: height)
        (panel.contentView as? RoundedClipView)?.applyClip()
        hosting?.layer?.cornerRadius = 12
        hosting?.layer?.cornerCurve = .continuous
        hosting?.layer?.masksToBounds = true
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.level = NSWindow.Level(rawValue: parent.level.rawValue + 2)

        if panel.parent !== parent {
            panel.parent?.removeChildWindow(panel)
            parent.addChildWindow(panel, ordered: .above)
        }
        panel.hasShadow = false
        panel.orderFront(nil)
        panel.display()
    }

    /// The rows' own height, once they are in the window. A fixed row height left an empty
    /// band under the last row, which is the window the user saw as too tall.
    private func measuredHeight(width: CGFloat) -> CGFloat {
        guard let hosting else { return 80 }
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.frame.size.width = width
        hosting.layoutSubtreeIfNeeded()
        let fitted = hosting.intrinsicContentSize.height
        hosting.sizingOptions = []
        return fitted > 24 ? fitted : 80
    }

    func hide() {
        searchPanelHovered = false
        panel?.orderOut(nil)
    }

    /// A click outside the app, or ⌘Tab: the panel is a floating child window and stays on screen
    /// after the app loses focus, and a SwiftUI update with stale `isEditing` would show it again.
    /// Tell the field's owner so its editing state ends along with the panel.
    private func watchFocus() {
        guard focusObserver == nil else { return }
        focusObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main,
        ) { _ in
            Task { @MainActor in
                SearchPanelController.shared.hide()
                // Clear the field's editing state directly: by resign time the first responder
                // may already be gone, so `endToolbarSearchFieldEditing` would do nothing.
                NotificationCenter.default.post(
                    name: .toolbarSearchFieldEditingEnded,
                    object: nil,
                )
            }
        }
    }
    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false,
        )
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // No window shadow: on a rounded panel it draws a dark rectangular fringe on the edge.
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
        watchFocus()

        // Liquid Glass draws the surface. A menu material under it doubles the edge and
        // reads as a dark rim. The window shadow stays off: on this rounded panel it draws
        // a dark rectangular fringe.
        let container = RoundedClipView(frame: NSRect(x: 0, y: 0, width: 260, height: 60))
        container.wantsLayer = true
        container.layer?.backgroundColor = .clear

        let hosting = ClearHostingView(rootView: AnyView(EmptyView()))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        hosting.layer?.isOpaque = false
        container.addSubview(hosting)
        panel.contentView = container

        self.panel = panel
        self.hosting = hosting
        return panel
    }
}

/// The panel's rows. An `NSHostingView` is opaque, and that opaque plate showed as a dark
/// rectangle around the rounded material.
private final class ClearHostingView: NSHostingView<AnyView> {
    override var isOpaque: Bool { false }
}

/// Clips the panel to the same continuous corners as the glass. Without it the window stays
/// a rectangle, and its corners stick out past the glass as square noses.
private final class RoundedClipView: NSView {
    override var isOpaque: Bool { false }

    override func layout() {
        super.layout()
        applyClip()
    }

    func applyClip() {
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = .clear
    }
}

/// Hands the panel's state from SwiftUI to the window that draws it.
struct SearchPanelWindow: NSViewRepresentable {
    let items: [SearchPanelItem]
    let highlight: Int?
    let isEditing: Bool
    let placement: SearchFieldPlacement?
    let accent: Color
    let activate: (SearchPanelItem) -> Void
    let onDismiss: () -> Void

    func makeNSView(context _: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ view: NSView, context _: Context) {
        SearchPanelController.shared.present(
            items: items,
            highlight: highlight,
            isEditing: isEditing,
            placement: placement,
            parent: view.window ?? searchFieldWindow(),
            accent: accent,
            activate: activate,
            onDismiss: onDismiss,
        )
    }

    /// The window whose toolbar holds the field, for the update that runs before this view is in
    /// a window of its own.
    private func searchFieldWindow() -> NSWindow? {
        NSApp.windows.first {
            firstSearchField(in: $0.contentView?.superview ?? $0.contentView) != nil
        }
    }
}
