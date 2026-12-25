//
//  TrackListRowView.swift
//  Swiftify
//
//  One song in the playlist and album lists: art beside the title, the artist and time in their
//  columns, and the row's own controls, in Music's measured columns.
//

import SwiftUI

/// The columns of the song list, measured once for the header and every row so the two cannot
/// drift apart. Song and Artist share what the fixed columns leave; the stars sit between them,
/// and the actions end the row.
struct TrackColumns {
    static let spacing: CGFloat = 16
    static let horizontalPadding: CGFloat = 32
    static let rowHeight: CGFloat = 60

    let song: CGFloat
    let rating: CGFloat = 76
    let artist: CGFloat
    let showsPlays: Bool
    let plays: CGFloat
    let time: CGFloat = 58
    let actions: CGFloat = 84

    init(width: CGFloat, showsPlays: Bool = false) {
        self.showsPlays = showsPlays
        plays = showsPlays ? 88 : 0
        let fixed = Self.horizontalPadding * 2 + rating + time + actions + Self.spacing * 4
            + (showsPlays ? plays + Self.spacing : 0)
        let flexible = max(width - fixed, 260)
        song = (flexible * 0.58).rounded()
        artist = flexible - song
    }
}

struct TrackListRowView: View {
    let row: TrackTableRow
    let columns: TrackColumns
    let selectionId: String?
    let currentSection: NavigationItem
    var showsNumber = false
    var subtitle: ((Track) -> String)?
    let isSelected: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onNewPlaylist: () -> Void
    let onInfo: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(TrackService.self) private var trackService
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(\.appAccent) private var accent

    @State private var isHovering = false
    @State private var showPlaylistPicker = false

    private static let artworkShape = AnyShape(.rect(cornerRadius: 4))

    /// Compared by uri, as the search's rows do: the id the player reports and the id a row was
    /// built from can be two market ids for one recording, and then a row said "not playing"
    /// while the song in it was — the band appeared for some tracks and not others.
    /// Either identity the player reports, matched against either the row's: the queue names
    /// the playing track by uri, and a row built from a market id and one built from the
    /// original id are the same song. Asking for both is what keeps a row from saying "not
    /// playing" while its song plays.
    private var isPlaying: Bool {
        if let uri = playbackViewModel.currentTrackUri, uri == row.track.uri {
            return true
        }
        return playbackViewModel.currentTrackId == row.track.id
    }

    /// The line under the title: the album and its year in a playlist, whatever the page asks for,
    /// or nothing where the artist has a column of its own.
    private var subtitleText: String {
        if let subtitle {
            return subtitle(row.track)
        }
        let year = row.track.albumId.flatMap { store.albums[$0]?.releaseYear }
        return [row.track.albumName, year].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        ZStack(alignment: .leading) {
            if isSelected {
                // Music's chosen row is a rounded bar inset from the row's own content, in the
                // app's glass with the accent breathed into it.
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                shape
                    .glassEffect(.regular.tint(accent), in: shape)
                    .padding(.horizontal, TrackColumns.horizontalPadding - 12)
            } else if isHovering {
                Rectangle()
                    .fill(Color.primary.opacity(0.05))
            }

            HStack(spacing: TrackColumns.spacing) {
                HStack(spacing: 10) {
                    if showsNumber {
                        Text(verbatim: "\(row.number)")
                            .font(.subheadline)
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                            .monospacedDigit()
                            .frame(width: 22, alignment: .trailing)
                    }

                    // The cover stays on a selected row; the play glyph sits over it.
                    Artwork(
                        images: row.track.images,
                        size: 40,
                        shape: Self.artworkShape,
                        symbol: "music.note",
                        symbolFont: .caption,
                    )
                    .overlay {
                        if isHovering {
                            Button(action: onPlay) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 40, height: 40)
                                    .background(.black.opacity(0.38), in: Self.artworkShape)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help("detail.play")
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(row.track.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(
                                    isSelected
                                        ? AnyShapeStyle(Color.white)
                                        : (isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary)),
                                )
                                .lineLimit(1)

                            if isPlaying {
                                Image(systemName: "waveform")
                                    .font(.caption)
                                    .symbolEffect(.variableColor.iterative, isActive: playbackViewModel.isPlaying)
                                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tint))
                            }
                        }
                        if !subtitleText.isEmpty {
                            Text(subtitleText)
                                .font(.caption)
                                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .frame(width: columns.song, alignment: .leading)

                // Spotify has no ratings; the column holds the favourite heart instead, as
                // Music's ratings column is the one place for a song's own mark.
                Button {
                    Task {
                        try? await trackService.toggleFavorite(trackId: row.track.id)
                    }
                } label: {
                    Image(systemName: store.isFavorite(row.track.id) ? "heart.fill" : "heart")
                        .foregroundStyle(
                            isSelected
                                ? Color.white
                                : (store.isFavorite(row.track.id) ? Color.red : Color.secondary),
                        )
                }
                .buttonStyle(.plain)
                .modifier(DarkWhenSelected(isSelected: isSelected))
                .frame(width: columns.rating, alignment: .leading)

                Text(row.track.artistName)
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .lineLimit(1)
                    .frame(width: columns.artist, alignment: .leading)

                if columns.showsPlays {
                    Text(verbatim: row.track.playcountFormatted ?? "")
                        .font(.subheadline)
                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                        .monospacedDigit()
                        .frame(width: columns.plays, alignment: .trailing)
                }

                Text(row.track.durationFormatted)
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .monospacedDigit()
                    .frame(width: columns.time, alignment: .trailing)

                RowActions(
                    row: row,
                    currentSection: currentSection,
                    selectionId: selectionId,
                    newPlaylist: onNewPlaylist,
                    addToPlaylist: { showPlaylistPicker = true },
                    showInfo: onInfo,
                    showsSecondaryActions: isHovering || isSelected,
                    showsHeart: false,
                )
                .modifier(DarkWhenSelected(isSelected: isSelected))
                .frame(width: columns.actions, alignment: .trailing)
            }
            .padding(.horizontal, TrackColumns.horizontalPadding)
        }
        .frame(maxWidth: .infinity)
        .frame(height: TrackColumns.rowHeight)
        // The playing row is a band of the accent, as the search's rows draw it: the waveform
        // and the coloured title say which song is on, and the band says which row it is.
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isPlaying && !isSelected
                        ? AnyShapeStyle(.tint.opacity(0.12))
                        : AnyShapeStyle(Color.clear),
                )
                .padding(.horizontal, TrackColumns.horizontalPadding - 6)
        }
        .overlay(alignment: .bottom) {
            // Music's rows are divided by a hairline that starts with the row's own margin.
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 1)
                .padding(.horizontal, TrackColumns.horizontalPadding)
                .opacity(isSelected ? 0 : 1)
        }
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        // The two taps in this order: a double-click plays, a single one selects.
        .onTapGesture(count: 2, perform: onPlay)
        .onTapGesture(perform: onSelect)
        .contextMenu {
            RowMenu(
                row: row,
                currentSection: currentSection,
                selectionId: selectionId,
                addToPlaylist: { showPlaylistPicker = true },
                newPlaylist: onNewPlaylist,
            )
        }
        .addToPlaylistPicker(isPresented: $showPlaylistPicker, track: row.track)
        .draggable(SongDrag(trackId: row.track.id, reorderId: row.id))
        .opacity(row.track.isPlayable ? 1 : 0.5)
        // Temporary: one line for a row whose song is the one playing but whose identities do
        // not meet, which is the case that leaves a row unmarked.
        .task(id: playbackViewModel.currentTrackUri) {
            guard let playing = playbackViewModel.currentTrack,
                  !isPlaying,
                  playing.name.localizedStandardCompare(row.track.name) == .orderedSame
            else { return }

            debugLog(
                "TrackRow",
                "unmarked \(row.track.name): row uri \(row.track.uri) id \(row.track.id) — "
                    + "player uri \(playbackViewModel.currentTrackUri ?? "nil") id \(playbackViewModel.currentTrackId ?? "nil")",
            )
        }
        .help(ifAny: row.track.unplayableMessage)
    }
}

/// The row's controls read as dark-mode content on the accent colour, where their primary ink is
/// white; everywhere else they keep the window's scheme.
struct DarkWhenSelected: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        if isSelected {
            content.environment(\.colorScheme, .dark)
        } else {
            content
        }
    }
}
