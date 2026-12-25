//
//  NowPlayingInspector.swift
//  Swiftify
//
//  "Now Playing": the playing track large, the list it plays from, and what comes next
//

import SwiftUI

/// The window's queue drawer: the playing track's cover, title, artist and album, the playlist
/// or album it plays from — a link where that has a page — and everything still to come in the
/// queue, each of which plays on a click.
struct NowPlayingInspector: View {
    @Environment(AppStore.self) private var store
    @Environment(PlayerModel.self) private var player
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(PlaylistService.self) private var playlistService
    @Environment(WindowState.self) private var windowState
    @Environment(\.colorScheme) private var colorScheme

    static let width: CGFloat = 320

    /// The drawer's own colour, so the Canvas dissolves into the panel in either appearance
    /// instead of painting a black bar through a light window.
    private var fadeColor: Color {
        Color(nsColor: .underPageBackgroundColor)
    }

    private var overlayTextColor: Color {
        colorScheme == .dark ? .white : .primary
    }

    private enum QueueSort {
        case queue, title, artist, time
    }

    @State private var queueSort: QueueSort = .queue
    @State private var showNewPlaylistDialog = false
    @State private var showPlaylistPicker = false
    /// The order the user dragged Up Next into, as row keys. A view order: the player's queue is
    /// Spotify's own and has no reorder command, so this changes what the drawer lists, not what
    /// plays next.
    @State private var manualOrder: [String] = []

    /// Whether the playing track's Canvas replaces its cover. Off keeps the cover, as before.
    @AppStorage("showTrackCanvas") private var showTrackCanvas = true

    /// The open page's cover colour, laid over the drawer so it matches the sidebar while a
    /// playlist, album or artist is open.
    @State private var selectionTint: Color?

    /// The colour the drawer takes: the open playlist, album or artist; the playing track's
    /// cover on a page with none of those, as the start page; the app's accent when nothing
    /// plays.
    private var displayedImages: ImageSet? {
        if let id = navigationCoordinator.selectedPlaylistId {
            return store.playlists[id]?.images
        }
        if let id = navigationCoordinator.selectedAlbumId {
            return store.albums[id]?.images
        }
        if let id = navigationCoordinator.selectedArtistId {
            return store.artists[id]?.images
        }
        return playbackViewModel.currentTrack?.images
    }

    var body: some View {
        Group {
            if player.isDJActive {
                DJInspectorView()
                    .drawerBackdrop(nil)
            } else {
                drawer
                    .drawerBackdrop(displayedImages)
                    .overlay {
                        if let selectionTint {
                            selectionTint
                                .opacity(colorScheme == .dark ? 0.08 : 0.05)
                                .ignoresSafeArea()
                                .allowsHitTesting(false)
                        }
                    }
                    .task(id: displayedImages) {
                        if let images = displayedImages {
                            selectionTint = await CoverPalette.tint(for: images)
                        } else {
                            selectionTint = nil
                        }
                    }
            }
        }
    }

    /// Music's two panes under the cover: what comes next, and the words of what plays now.
    ///
    /// Read from `WindowState` rather than kept here, so the View menu's Lyrics item and this
    /// picker are one state: the menu opens the drawer on the lyrics, the picker goes back.
    private var panePicker: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                paneButton("inspector.up_next", showsLyrics: false)
                paneButton("inspector.lyrics", showsLyrics: true)
            }
        }
        // Centred, and never focused: a focused control takes the space bar, which plays and
        // pauses.
        .frame(maxWidth: .infinity)
        .focusable(false)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    /// One pane as a glass capsule; the open one is the prominent style, as the start page's
    /// range picker is.
    @ViewBuilder
    private func paneButton(_ title: LocalizedStringKey, showsLyrics: Bool) -> some View {
        let button = Button {
            windowState.showsLyrics = showsLyrics
        } label: {
            Text(title)
                .font(.callout)
                .padding(.horizontal, 10)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .help(Text(title))

        if windowState.showsLyrics == showsLyrics {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let track = playbackViewModel.currentTrack {
                nowPlaying(track)
                panePicker

                if windowState.showsLyrics {
                    LyricsView(track: track)
                } else {
                    upNext
                }
            } else {
                ContentUnavailableView("inspector.nothing_playing", systemImage: "music.note")
            }
        }
        // The inspector runs under the transparent toolbar with the rest of the page; its own
        // content starts below the toolbar so the Canvas cannot sit behind the search field.
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func nowPlaying(_ track: Track) -> some View {
        let cover = Artwork(
            images: track.images,
            size: 420,
            shape: AnyShape(.rect(cornerRadius: 0)),
            symbol: "music.note",
            symbolFont: .system(size: 96),
        )

        return VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if showTrackCanvas {
                        CanvasVideoView(trackURI: track.uri) {
                            cover
                        }
                    } else {
                        cover
                    }
                }
                .frame(width: Self.width, height: 420)
                .clipped()
                // The scrim goes inside the mask so the Canvas and the scrim dissolve together
                // into the drawer's material: an opaque colour would end at a tone of its own,
                // darker than the panel, and leave a band where the fade meets it.
                .overlay {
                    ZStack {
                        fadeColor
                            .opacity(colorScheme == .dark ? 0.18 : 0.10)

                        LinearGradient(
                            colors: [.clear, fadeColor],
                            startPoint: .top,
                            endPoint: .bottom,
                        )
                        .frame(height: 300)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .allowsHitTesting(false)
                }
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.25),
                            .init(color: .black, location: 0.72),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom,
                    )
                }

                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.name)
                            .font(.title.bold())
                        Text(track.artistName)
                    }
                    .lineLimit(1)

                    Spacer(minLength: 4)

                    addToPlaylistMenu(track)
                }
                .foregroundStyle(overlayTextColor)
                .padding(16)
            }
            .frame(width: Self.width, height: 420)
            .overlay(alignment: .topLeading) {
                if let context = contextInfo {
                    contextTitle(context)
                        .padding(16)
                }
            }

            if let albumName = track.albumName {
                Text(albumName)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .newPlaylistPrompt(isPresented: $showNewPlaylistDialog, trackId: track.id, onAdded: {})
        .addToPlaylistPicker(isPresented: $showPlaylistPicker, track: track)
    }

    /// The track's way into a playlist, over the Canvas beside its name: one glass button that
    /// opens the picker, where the playlists can be searched.
    private func addToPlaylistMenu(_ track: Track) -> some View {
        Button {
            showPlaylistPicker = true
        } label: {
            // The system's glass, not a material drawn by hand: over the Canvas a
            // `ultraThinMaterial` circle disappeared into the picture, and the glyph in it was
            // `text.badge.plus`, whose two parts read as one speck at this size.
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(.circle)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .fixedSize()
        .help("track.menu.add_to_playlist")
    }

    /// The queue's context: the playlist or album it was started from, named as the store names
    /// it and linked to its page where it has one.
    private var contextInfo: (route: Route?, name: String)? {
        guard let queue = player.queue, let uri = queue.context else { return nil }

        let route = Route(contextUri: uri)
        let ownName = if let selection = route?.selection {
            store.name(of: selection)
        } else {
            route?.section?.title
        }

        guard let name = ownName ?? queue.contextName else { return nil }
        return (route, name)
    }

    /// The playlist or album the queue was started from, named over the Canvas as Spotify names
    /// it — and a link to its page where it has one.
    @ViewBuilder
    private func contextTitle(_ context: (route: Route?, name: String)) -> some View {
        let label = Text(context.name)
            .font(.headline)
            .foregroundStyle(overlayTextColor)
            .lineLimit(1)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)

        if let route = context.route {
            Button {
                navigationCoordinator.navigate(to: route)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .help(Text("queue.context_name \(context.name)"))
        } else {
            label
        }
    }

    /// Everything the store has metadata for, so the drawer is the queue rather than a preview.
    private var upNextRows: [(entry: QueueEntry, track: Track, row: PlaybackViewModel.QueueRow)] {
        player.queueEntries.nextRows(in: store.tracks)
    }

    /// Up Next in the chosen order. Only the drawer's order changes; the player's queue is
    /// untouched, and an ordered list is a way to look at it, not to play it that way.
    private var sortedUpNext: [(entry: QueueEntry, track: Track, row: PlaybackViewModel.QueueRow)] {
        let rows = upNextRows
        switch queueSort {
        case .queue:
            return rows
        case .title:
            return rows.sorted { $0.track.name.localizedStandardCompare($1.track.name) == .orderedAscending }
        case .artist:
            return rows.sorted {
                $0.track.artistName.localizedStandardCompare($1.track.artistName) == .orderedAscending
            }
        case .time:
            return rows.sorted { $0.track.durationMs < $1.track.durationMs }
        }
    }

    private var displayedUpNext: [(entry: QueueEntry, track: Track, row: PlaybackViewModel.QueueRow)] {
        let rows = sortedUpNext
        guard queueSort == .queue, !manualOrder.isEmpty else { return rows }

        var rank: [String: Int] = [:]
        for (index, key) in manualOrder.enumerated() {
            rank[key] = index
        }

        return rows.enumerated()
            .sorted { lhs, rhs in
                let left = rank[queueKey(lhs.element.entry)] ?? manualOrder.count + lhs.offset
                let right = rank[queueKey(rhs.element.entry)] ?? manualOrder.count + rhs.offset
                return left < right
            }
            .map { $0.element }
    }

    private func queueKey(_ entry: QueueEntry) -> String {
        entry.uid ?? entry.trackId
    }

    /// Puts `id` before `target` in the drawer's order.
    private func moveQueueRow(_ id: String, before target: String) {
        guard id != target else { return }

        var keys = displayedUpNext.map { queueKey($0.entry) }
        guard let from = keys.firstIndex(of: id) else { return }
        keys.remove(at: from)
        guard let to = keys.firstIndex(of: target) else { return }
        keys.insert(id, at: to)

        manualOrder = keys
        queueSort = .queue
    }

    private var upNext: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(localizedNumberString("metadata.tracks", player.queueEntries.nextTracks.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()

                Menu {
                    Button("queue.order") {
                        queueSort = .queue
                        manualOrder = []
                    }
                    Divider()
                    Button("table.song") {
                        queueSort = .title
                    }
                    Button("table.artist") {
                        queueSort = .artist
                    }
                    Button("table.time") {
                        queueSort = .time
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("queue.sort")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            ScrollView {
                VStack(spacing: 2) {
                    // By the row's uid, which stays with it as the queue advances, so the rows
                    // that remain keep their covers; by position where there is none, as a track
                    // can be queued twice.
                    ForEach(displayedUpNext.enumerated().map { (id: $0.element.entry.uid ?? String($0.offset), next: $0.element) }, id: \.id) { item in
                        let next = item.next
                        Button {
                            // One Spotify will not play starts nothing, as in `TrackRow`: the skip
                            // would step over it and interrupt what plays for a later track.
                            if let message = next.track.unplayableMessage {
                                playbackViewModel.errorMessage = message
                            } else {
                                playbackViewModel.play(queueRow: next.row)
                            }
                        } label: {
                            UpNextRow(track: next.track)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("queue.remove", role: .destructive) {
                                playbackViewModel.removeFromQueue(next.entry)
                            }
                        }
                        .draggable(queueKey(next.entry))
                        .dropDestination(for: String.self) { ids, _ in
                            guard let id = ids.first else { return false }
                            moveQueueRow(id, before: queueKey(next.entry))
                            return true
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
        }
    }
}

/// One of the next tracks: the cover, title over artist, and the duration, with a play glyph
/// where the pointer rests.
private struct UpNextRow: View {
    let track: Track

    @State private var isHovering = false

    /// Built once rather than on every redraw, as `TrackRow`'s is.
    private static let artworkShape = AnyShape(.rect(cornerRadius: 4))

    var body: some View {
        HStack(spacing: 10) {
            Artwork(
                images: track.images,
                size: 32,
                shape: Self.artworkShape,
                symbol: "music.note",
                symbolFont: .caption,
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(track.name)
                Text(track.artistName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            if isHovering, track.isPlayable {
                Image(systemName: "play.fill")
                    .font(.caption)
                    .foregroundStyle(.primary)
            } else {
                Text(track.durationFormatted)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(isHovering ? Color.primary.opacity(0.06) : Color.clear, in: .rect(cornerRadius: 6))
        .overlay(alignment: .bottom) {
            // A Divider here would be vertical: the overlay is laid out inside the row's HStack.
            // Inset to where the text starts, as Music's queue rows are divided.
            Rectangle()
                .fill(.separator)
                .frame(height: 1)
                .opacity(0.5)
                .padding(.leading, 42)
        }
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        // Dimmed, with the reason, as in every other list.
        .opacity(track.isPlayable ? 1 : 0.5)
        .help(ifAny: track.unplayableMessage)
    }
}
