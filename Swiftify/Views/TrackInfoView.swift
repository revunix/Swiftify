//
//  TrackInfoView.swift
//  Swiftify
//
//  What a track is: the album it came from, when it was released, and when it entered the list
//  it is shown in. Opened from the info button on a row.
//

import SwiftUI

struct TrackInfoView: View {
    let track: Track
    /// When the playlist row was added, where the row has one; nil from an album or a queue.
    var addedAt: Date?

    @Environment(AppStore.self) private var store
    @Environment(AlbumService.self) private var albumService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var showsCredits = false

    private var album: Album? {
        track.albumId.flatMap { store.albums[$0] }
    }

    private static let artworkShape = AnyShape(.rect(cornerRadius: 8))

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                Artwork(
                    images: track.images,
                    size: 104,
                    shape: Self.artworkShape,
                    symbol: "music.note",
                    symbolFont: .system(size: 32),
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.name)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)

                    Text(track.artistName)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let album {
                        Button(album.name) {
                            navigationCoordinator.navigateToAlbumSection(albumId: album.id)
                            dismiss()
                        }
                        .buttonStyle(.link)
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                infoRow("track.info.album", album?.name ?? track.albumName)
                infoRow("track.info.released", album?.releaseDate.map { formatReleaseDate($0) })
                infoRow("track.info.duration", track.durationFormatted)
                infoRow("track.info.track_number", track.trackNumber.map(String.init))
                infoRow(
                    "track.info.added",
                    addedAt?.formatted(date: .abbreviated, time: .omitted),
                )
            }

            if let message = track.unplayableMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("credits.title") {
                    showsCredits = true
                }
                .buttonStyle(.bordered)

                Spacer()
                Button("action.done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 440)
        .sheet(isPresented: $showsCredits) {
            CreditsView(track: track)
        }
        .task {
            // A playlist's rows carry their album's name but not its date; the page fetches it.
            guard let albumId = track.albumId,
                  store.albums[albumId]?.detailsLoaded != true
            else { return }
            try? await albumService.ensureAlbumLoaded(albumId: albumId)
        }
    }

    @ViewBuilder
    private func infoRow(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            GridRow {
                Text(label)
                    .foregroundStyle(.secondary)
                Text(value)
            }
        }
    }
}
