//
//  QueueListView.swift
//  Swiftify
//
//  Displays the player's queue, as `PlayerModel.queueEntries` gives it
//

import SwiftUI

extension Notification.Name {
    static let scrollToCurrentTrack = Notification.Name("scrollToCurrentTrack")

    /// The toolbar's search field stopped being edited, from a click elsewhere or from the app
    /// ending its editing as a section opens. What hangs under the field reads it to go away.
    static let toolbarSearchFieldEditingEnded = Notification.Name("toolbarSearchFieldEditingEnded")

    // Toolbar menu actions
    static let showArtistUnfollowConfirmation = Notification.Name("showArtistUnfollowConfirmation")
    static let showPlaylistEditDetails = Notification.Name("showPlaylistEditDetails")
    static let showPlaylistCoverPicker = Notification.Name("showPlaylistCoverPicker")
    static let showPlaylistRemoveCoverConfirmation = Notification.Name("showPlaylistRemoveCoverConfirmation")
    static let showPlaylistDeleteConfirmation = Notification.Name("showPlaylistDeleteConfirmation")
    static let showPlaylistUnfollowConfirmation = Notification.Name("showPlaylistUnfollowConfirmation")
}

extension View {
    /// Runs `action` when one of the toolbar menu actions above is addressed to this view's
    /// entity.
    ///
    /// The toolbar has no way to reach the open detail view but a notification, and every
    /// detail view asks the same question of the ones it receives: is this one for me? The
    /// entity id travels as the notification's object.
    func onToolbarAction(
        _ name: Notification.Name,
        addressedTo id: String,
        perform action: @escaping () -> Void,
    ) -> some View {
        onReceive(NotificationCenter.default.publisher(for: name)) { notification in
            guard notification.object as? String == id else { return }
            action()
        }
    }
}

struct QueueListView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlayerModel.self) private var player
    @Environment(PlaybackViewModel.self) private var playbackViewModel

    @State private var selectedRowId: String?
    @State private var newPlaylistTrackId: String?
    @State private var infoRow: TrackTableRow?

    // MARK: - Row building

    private struct QueueSection: Identifiable {
        enum Kind { case previous, current, next }
        var id: Kind { kind }
        let kind: Kind
        let rows: [TrackTableRow]
        let plays: [PlaybackViewModel.QueueRow]
    }

    /// Splits the queue into three sections: previous, current, next.
    private func sections() -> (sections: [QueueSection], currentRowId: String?) {
        let queue = player.queueEntries
        var usedIds: Set<String> = []
        var currentRowId: String?

        func makeRow(_ entry: QueueEntry, _ track: Track, _ play: PlaybackViewModel.QueueRow, number: Int) -> (TrackTableRow, PlaybackViewModel.QueueRow) {
            var id: String = switch play {
            case let .previous(index, _): entry.uid ?? "p\(index)"
            case .current: entry.uid ?? "current"
            case let .next(index, _, _): entry.uid ?? "n\(index)"
            }
            if !usedIds.insert(id).inserted {
                id += "#\(number)"
                usedIds.insert(id)
            }
            if case .current = play { currentRowId = id }
            let isPast = if case .previous = play { true } else { false }
            let row = TrackTableRow(
                id: id,
                number: number,
                track: track,
                isDimmed: isPast || entry.provider == .unavailable,
                tag: entry.provider.tag,
            )
            return (row, play)
        }

        var prevRows: [TrackTableRow] = []
        var prevPlays: [PlaybackViewModel.QueueRow] = []
        var currRows: [TrackTableRow] = []
        var currPlays: [PlaybackViewModel.QueueRow] = []
        var nextRows: [TrackTableRow] = []
        var nextPlays: [PlaybackViewModel.QueueRow] = []
        var n = 1

        for (index, entry) in queue.previousTracks.enumerated() {
            if let track = store.tracks[entry.trackId] {
                let (row, play) = makeRow(entry, track, .previous(index: index, trackUri: track.uri), number: n)
                prevRows.append(row); prevPlays.append(play); n += 1
            }
        }
        if let entry = queue.currentTrack, let track = store.tracks[entry.trackId] {
            let (row, play) = makeRow(entry, track, .current, number: n)
            currRows.append(row); currPlays.append(play); n += 1
        }
        for next in queue.nextRows(in: store.tracks) {
            let (row, play) = makeRow(next.entry, next.track, next.row, number: n)
            nextRows.append(row); nextPlays.append(play); n += 1
        }

        var result: [QueueSection] = []
        if !prevRows.isEmpty { result.append(QueueSection(kind: .previous, rows: prevRows, plays: prevPlays)) }
        if !currRows.isEmpty { result.append(QueueSection(kind: .current, rows: currRows, plays: currPlays)) }
        if !nextRows.isEmpty { result.append(QueueSection(kind: .next, rows: nextRows, plays: nextPlays)) }

        return (result, currentRowId)
    }

    var body: some View {
        let (sects, currentRowId) = sections()
        let allEmpty = sects.isEmpty

        GeometryReader { proxy in
            let columns = TrackColumns(width: proxy.size.width)

            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        QueueHeader()

                        if allEmpty {
                            emptyView
                        } else {
                            ForEach(sects, id: \.kind) { section in
                                sectionHeader(section)

                                ForEach(Array(section.rows.enumerated()), id: \.element.id) { idx, row in
                                    TrackListRowView(
                                        row: row,
                                        columns: columns,
                                        selectionId: nil,
                                        currentSection: .queue,
                                        showsNumber: false,
                                        subtitle: { _ in row.tag.map { "· \($0)" } ?? "" },
                                        isSelected: selectedRowId == row.id,
                                        onSelect: { selectedRowId = row.id },
                                        onPlay: {
                                            playbackViewModel.play(queueRow: section.plays[idx])
                                        },
                                        onNewPlaylist: { newPlaylistTrackId = row.track.id },
                                        onInfo: { infoRow = row },
                                    )
                                    .id(row.id)
                                    .opacity(row.isDimmed ? 0.5 : 1)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 32)
                }
                .onReceive(NotificationCenter.default.publisher(for: .scrollToCurrentTrack)) { _ in
                    guard let currentRowId else { return }
                    withAnimation { scrollProxy.scrollTo(currentRowId, anchor: .center) }
                }
            }
        }
        .playerBarClearance()
        .newPlaylistPrompt(
            isPresented: Binding(get: { newPlaylistTrackId != nil }, set: { if !$0 { newPlaylistTrackId = nil } }),
            trackId: newPlaylistTrackId,
            onAdded: {},
        )
        .sheet(item: $infoRow) { row in
            TrackInfoView(track: row.track, addedAt: row.addedAt)
        }
    }

    // MARK: - Section header

    /// The section's name, with how many rows it holds — except "now playing", which is one.
    @ViewBuilder
    private func sectionHeader(_ section: QueueSection) -> some View {
        switch section.kind {
        case .previous:
            SectionHeader(title: Text("queue.section.previous")) {
                countBadge(section.rows.count)
            }
        case .current:
            SectionHeader(Text("queue.section.now_playing"))
        case .next:
            SectionHeader(title: Text("queue.section.next")) {
                countBadge(section.rows.count)
            }
        }
    }

    private func countBadge(_ count: Int) -> some View {
        Text(verbatim: "\(count)")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    // MARK: - Empty state

    private var emptyView: some View {
        ContentUnavailableView(
            "empty.queue_empty",
            systemImage: "list.bullet",
            description: Text("empty.queue_empty.description"),
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}

// MARK: - Queue header

/// "Queue", the counts, and where the queue plays from. A view of its own so device
/// reports (volume changes among them) redraw it and not the track list.
private struct QueueHeader: View {
    @Environment(AppStore.self) private var store
    @Environment(PlayerModel.self) private var player
    @Environment(DeviceService.self) private var deviceService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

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

    /// The song the queue sits on: the band's portrait and the colour it takes. Nil while the
    /// queue is empty or the track's metadata has not arrived, and the band is then plain.
    private var currentTrack: Track? {
        player.queueEntries.currentTrack.flatMap { store.tracks[$0.trackId] }
    }

    var body: some View {
        let queue = player.queueEntries

        HeroBand(tintSource: currentTrack?.images) {
            HStack(alignment: .center, spacing: 18) {
                if let track = currentTrack {
                    Artwork(
                        images: track.images,
                        size: 72,
                        shape: AnyShape(.rect(cornerRadius: 8)),
                        symbol: "music.note",
                        symbolFont: .title3,
                        shadowRadius: 6,
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("queue.title")
                        .font(.system(size: 30, weight: .bold))

                    if queue.length > 0 {
                        Text(verbatim: metadataLine(
                            localizedNumberString("metadata.tracks", queue.length),
                            String(localized: "queue.upcoming \(queue.nextTracks.count)"),
                        ))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }

                    if let device = player.activeDevice {
                        playingFromText(device: device)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func playingFromText(device: Device) -> some View {
        HStack(spacing: 4) {
            if let context = contextInfo {
                Text("queue.playing_from")

                if let route = context.route {
                    Button {
                        navigationCoordinator.navigate(to: route)
                    } label: {
                        Text("queue.context_name \(context.name)")
                            .foregroundStyle(.tint)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("queue.context_name \(context.name)")
                }

                Text("queue.on_device")
            } else {
                Text("queue.playing_on")
            }

            Image(systemName: deviceService.deviceIcon(for: device.type))
            Text(device.name)
        }
    }
}

// MARK: - TrackProvider tag

private extension TrackProvider {
    /// The short tag a queue row shows: Q queued by hand, C from the context, A autoplay.
    var tag: String? {
        switch self {
        case .queue: "Q"
        case .context: nil     // context rows are the majority — no tag keeps them clean
        case .autoplay: "A"
        case .unavailable: nil
        }
    }
}
