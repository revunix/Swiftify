//
//  AlbumDetailView.swift
//  Spotifly
//
//  Shows details for an album with track list, using normalized store
//

import SwiftUI

struct AlbumDetailView: View {
    let albumId: String

    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(AppStore.self) private var store
    @Environment(AlbumService.self) private var albumService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    @State private var isLoading = false
    @State private var failure: LoadFailure?
    @State private var showRemoveConfirmation = false
    @State private var selectedRowId: String?
    @State private var newPlaylistTrackId: String?
    @State private var infoRow: TrackTableRow?

    /// The album from the store — the only copy. Whatever a load puts there shows
    /// up here, including a load whose original view was torn down mid-flight.
    private var album: Album? {
        store.albums[albumId]
    }

    /// Tracks from the store for this album
    private var tracks: [Track] {
        album?.trackIds.compactMap { store.tracks[$0] } ?? []
    }

    var body: some View {
        // A ZStack, not a Group: a Group hands its `.task` to each branch, so switching
        // between loading and the error started the load again, forever.
        ZStack {
            if let album {
                albumContent(album)
            } else if let failure {
                InlineLoadError(failure: failure) { await loadAlbum() }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(album?.name ?? "")
        .task(id: albumId) {
            await loadAlbum()
        }
        .alert("album.remove.title", isPresented: $showRemoveConfirmation) {
            Button("action.cancel", role: .cancel) {}
            Button("album.remove.action", role: .destructive) {
                removeFromLibrary()
            }
        } message: {
            Text("album.remove.message \(album?.name ?? "")")
        }
    }

    private func albumContent(_ album: Album) -> some View {
        // Looked up once per redraw, for the header and the list both.
        let tracks = tracks
        let rows = tracks.enumerated().map {
            TrackTableRow(id: "\($0.offset)", number: $0.offset + 1, track: $0.element)
        }

        return GeometryReader { proxy in
            let columns = TrackColumns(width: proxy.size.width)

            ScrollView {
                LazyVStack(spacing: 0) {
                    header(album, tracks: tracks)
                    columnHeader(columns)

                    if isLoading, tracks.isEmpty {
                        ProgressView("loading.tracks")
                            .padding(.vertical, 48)
                    } else if let failure, tracks.isEmpty {
                        InlineLoadError(failure: failure) { await loadAlbum() }
                            .padding(24)
                    } else {
                        // A failed save or removal over the tracks there are.
                        if let failure {
                            InlineLoadError(failure: failure) { await loadAlbum() }
                                .padding(24)
                        }

                        ForEach(rows) { row in
                            TrackListRowView(
                                row: row,
                                columns: columns,
                                selectionId: albumId,
                                currentSection: .albums,
                                showsNumber: true,
                                subtitle: { _ in "" },
                                isSelected: selectedRowId == row.id,
                                onSelect: { selectedRowId = row.id },
                                onPlay: { play(row, in: album) },
                                onNewPlaylist: { newPlaylistTrackId = row.track.id },
                                onInfo: { infoRow = row },
                            )
                        }
                    }
                }
            }
        }
        .coverBackdrop(album.images)
        .playerBarClearance()
        .newPlaylistPrompt(
            isPresented: Binding(get: { newPlaylistTrackId != nil }, set: {
                if !$0 { newPlaylistTrackId = nil }
            }),
            trackId: newPlaylistTrackId,
            onAdded: {},
        )
        .sheet(item: $infoRow) { row in
            TrackInfoView(track: row.track, addedAt: row.addedAt)
        }
    }

    private func play(_ row: TrackTableRow, in album: Album) {
        Task {
            await playbackViewModel.play(uri: album.uri, trackIndex: row.number - 1, startingAtUri: row.track.uri)
        }
    }

    private func columnHeader(_ columns: TrackColumns) -> some View {
        HStack(spacing: TrackColumns.spacing) {
            Text("table.song")
                .frame(width: columns.song, alignment: .leading)
                .overlay(alignment: .trailing) { Divider().frame(height: 14) }
            Color.clear
                .frame(width: columns.rating)
            Text("table.artist")
                .frame(width: columns.artist, alignment: .leading)
                .overlay(alignment: .trailing) { Divider().frame(height: 14) }
            Text("table.time")
                .frame(width: columns.time, alignment: .trailing)
            Color.clear
                .frame(width: columns.actions)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, TrackColumns.horizontalPadding)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private func header(_ album: Album, tracks: [Track]) -> some View {
        let isSaved = store.userAlbumIds.contains(albumId)

        return DetailHeader(
            title: album.name,
        ) {
            Artwork.detailHeader(album.images, symbol: "music.note")
        } metadata: {
            HStack(spacing: 4) {
                // Only an album that names its artist can offer the way to them.
                if let artistId = album.artistId {
                    Button(album.artistName) {
                        navigationCoordinator.navigateToArtistSection(artistId: artistId)
                    }
                    .buttonStyle(.link)
                    .fontWeight(.semibold)
                } else {
                    Text(album.artistName)
                }
                // After the artist: the year it came out, the count, and the length once the
                // tracks are in.
                Text(verbatim: "\(String(localized: "metadata.separator")) " + metadataLine(
                    album.releaseYear,
                    localizedNumberString("metadata.tracks", album.trackCount),
                    tracks.isEmpty ? nil : totalDuration(of: tracks),
                ))
            }
        } actions: {
            PlayAndShuffleButtons {
                Task { await playbackViewModel.play(uri: album.uri) }
            } shuffle: {
                Task { await playbackViewModel.playShuffled(uri: album.uri, trackUris: tracks.map(\.uri)) }
            }
            .disabled(tracks.isEmpty)

            LibraryToggleButton(isOn: isSaved) {
                Task {
                    do {
                        try await albumService.saveAlbumToLibrary(albumId: albumId)
                    } catch {
                        failure = LoadFailure(message: String(localized: "error.save_album \(error.localizedDescription)"))
                    }
                }
            } confirmRemoval: {
                showRemoveConfirmation = true
            }
        }
    }

    private func loadAlbum() async {
        // Only claim to be loading when the track list is actually missing —
        // a cached album must not flash a spinner over its tracks.
        isLoading = album?.tracksLoaded != true
        failure = nil

        do {
            try await albumService.ensureAlbumLoaded(albumId: albumId)
        } catch {
            // A cancellation is this view going away, not a failure: the load keeps
            // running and its result is in the store for whatever replaces us.
            if !isCancellation(error) {
                failure = LoadFailure(error)
            }
        }

        isLoading = false
    }

    private func removeFromLibrary() {
        Task {
            do {
                // The page stays, as the toggle it was: the list keeps showing the album
                // selected while it is open.
                try await albumService.removeAlbumFromLibrary(albumId: albumId)
            } catch {
                failure = LoadFailure(message: String(localized: "error.remove_album \(error.localizedDescription)"))
            }
        }
    }
}
