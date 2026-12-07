//
//  StatsView.swift
//  Swiftify
//
//  The statistics page: what Spotify says this account has played most.
//

import SwiftUI

/// What Spotify knows about the account's listening: its most played tracks and artists over
/// three ranges, and the albums those tracks keep coming from.
///
/// **Lists, not counts.** Spotify's client APIs answer *which* tracks, not how often — the
/// listening numbers belong to a mobile-only service that refuses a desktop client, measured
/// 2026-12-04. The one count here is the album tally, worked out from the tracks themselves.
///
/// **One cover leads.** The page used to draw ten equal rows, which said nothing about the track
/// Spotify had put first: the range's first track is drawn once at size, and the places under it
/// are a card of rows two or three to a line, as a chart's lower half reads in a magazine. The
/// artists and albums keep the shelves' own cards, and the albums wrap into a grid, where the
/// horizontal row hid eight of the ten behind an arrow.
struct StatsView: View {
    @Environment(AppStore.self) private var store
    @Environment(SpotifyStatsService.self) private var statsService
    @Environment(PlayHistoryService.self) private var history

    /// Kept across launches, as the start page's own range is.
    @AppStorage("statsRange") private var range: TopContentRange = .short

    /// How many rows the track list holds; the rest of Spotify's fifty are a scroll of covers.
    private static let trackLimit = 10
    /// The cards' art: smaller than the start page's, which leads with one shelf at a time, and
    /// large enough for the rank badge to sit on the cover rather than beside it.
    private static let artistSize: CGFloat = 140
    private static let albumSize: CGFloat = 150

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                hero
                content
            }
            .padding(.bottom, 32)
        }
        .task(id: range) {
            await statsService.load(range: range)
        }
        .refreshable {
            await statsService.load(range: range, forceRefresh: true)
        }
    }

    // MARK: - Hero

    /// The page's band: its name, the range picker and what this Mac has counted, tinted by the
    /// range's top track. No account identity — the page is always about the signed-in account.
    private var hero: some View {
        let topTrack = statsService.page(for: range).flatMap {
            $0.trackIds.first.flatMap { store.tracks[$0] }
        }
        let minutes = history.minutesThisMonth { store.tracks[$0]?.durationMs }
        let plays = history.entries.count

        return HeroBand(tintSource: topTrack?.images) {
            HStack(alignment: .bottom, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("nav.stats")
                        .font(.system(size: 34, weight: .bold))
                    Text("stats.via")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    rangePicker
                        .padding(.top, 14)
                }

                Spacer(minLength: 16)

                // What the app knows for itself, beside what Spotify lists: the two numbers the
                // band has, and the reason the page has a local half at all.
                HStack(alignment: .bottom, spacing: 10) {
                    if minutes > 0 {
                        countTile(minutes, Text("stats.month.label"))
                    }
                    if plays > 0 {
                        countTile(plays, Text("stats.plays.label"))
                    }
                }
            }
        }
    }

    /// One of the band's numbers: the figure over what it counts.
    private func countTile(_ value: Int, _ label: Text) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value, format: .number)
                .font(.system(size: 26, weight: .bold))
                .monospacedDigit()
            label
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
        }
    }

    // MARK: - Range

    private var rangePicker: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(TopContentRange.allCases, id: \.self) { option in
                    if option == range {
                        rangeButton(option)
                            .buttonStyle(.glassProminent)
                    } else {
                        rangeButton(option)
                            .buttonStyle(.glass)
                    }
                }
            }
        }
        // Never focused: a focused control takes the space bar, which plays and pauses.
        .focusable(false)
    }

    private func rangeButton(_ option: TopContentRange) -> some View {
        Button {
            range = option
        } label: {
            Text(option.statsTitleKey)
                .font(.callout)
                .padding(.horizontal, 10)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .help(option.statsTitleKey)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let failure = statsService.failure(for: range) {
            failureState(failure)
        } else if let page = statsService.page(for: range) {
            if page.trackIds.isEmpty, page.artistIds.isEmpty {
                ContentUnavailableView("stats.empty", systemImage: "chart.bar")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
            } else {
                topTracksSection(page)
                topArtistsSection(page)
                topAlbumsSection(page)
                weeksSection()
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 80)
        }
    }

    /// Spotify's own reason, and the one button that answers it.
    private func failureState(_ failure: String) -> some View {
        ContentUnavailableView {
            Label("stats.failed.title", systemImage: "exclamationmark.triangle")
        } description: {
            Text(failure)
        } actions: {
            Button("action.try_again") {
                Task { await statsService.load(range: range, forceRefresh: true) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - Top Tracks

    /// The range's tracks: the first on a card of its own, the places under it as rows.
    private func topTracksSection(_ page: SpotifyStatsService.Page) -> some View {
        let tracks = page.trackIds.prefix(Self.trackLimit).compactMap { store.tracks[$0] }

        return LazyVStack(alignment: .leading, spacing: 0) {
            if !tracks.isEmpty {
                SectionHeader(Text("stats.top_tracks"))

                VStack(spacing: 10) {
                    if let lead = tracks.first {
                        FeaturedTrackCard(track: lead)
                    }
                    if tracks.count > 1 {
                        StatsTrackGrid(tracks: Array(tracks.dropFirst()))
                    }
                }
                .padding(.horizontal, 28)
            }
        }
    }

    // MARK: - Top Artists

    private func topArtistsSection(_ page: SpotifyStatsService.Page) -> some View {
        let ranked = page.artistIds.compactMap { store.artists[$0] }
            .enumerated()
            .map { RankedArtist(rank: $0 + 1, artist: $1) }

        return LazyVStack(alignment: .leading, spacing: 0) {
            if !ranked.isEmpty {
                SectionHeader(Text("stats.top_artists"))
                CardRow(items: ranked) { ranked in
                    RankedArtistCard(ranked: ranked, size: Self.artistSize)
                }
            }
        }
    }

    // MARK: - Top Albums

    /// The albums as a grid rather than a row: ten covers on one page say more about a year's
    /// listening than ten behind an arrow, and the album tally has no order to page through.
    private func topAlbumsSection(_ page: SpotifyStatsService.Page) -> some View {
        let ranked = page.albums.enumerated()
            .map { RankedAlbum(rank: $0 + 1, album: $1) }

        return LazyVStack(alignment: .leading, spacing: 0) {
            if !ranked.isEmpty {
                SectionHeader(Text("stats.top_albums"))
                CardGrid {
                    ForEach(ranked) { ranked in
                        RankedAlbumCard(ranked: ranked, size: Self.albumSize)
                    }
                }
            }
        }
    }

    // MARK: - Past Weeks

    /// The weeks this Mac has played through, most recent first.
    ///
    /// **A play Spotify did not send us is not here.** Its client APIs carry no dates or counts,
    /// so this is the app's own record — the shape of the phone's "Past weeks", with what the
    /// app saw.
    private func weeksSection() -> some View {
        let weeks = history.weeks()
        let total = weeks.reduce(0) { $0 + $1.plays }
        let latestTop = weeks.first?.topTrackId.flatMap { store.tracks[$0] }

        return LazyVStack(alignment: .leading, spacing: 0) {
            if !weeks.isEmpty {
                SectionHeader(title: Text("stats.weeks")) {
                    Text(verbatim: localizedNumberString("stats.week.plays", total))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                VStack(alignment: .leading, spacing: 14) {
                    WeeksChart(weeks: weeks, store: store)

                    if let latestTop {
                        Divider()
                            .opacity(0.6)
                        weekTop(latestTop)
                    }
                }
                .padding(18)
                .glassCard(cornerRadius: 16)
                .padding(.horizontal, 28)
            }
        }
    }

    /// The week's most played, under the chart: its cover, what it is, and who plays it.
    private func weekTop(_ track: Track) -> some View {
        HStack(spacing: 10) {
            Artwork(
                images: track.images,
                size: 34,
                shape: AnyShape(.rect(cornerRadius: 5)),
                symbol: "music.note",
                symbolFont: .caption,
            )

            VStack(alignment: .leading, spacing: 1) {
                Text("stats.week.top")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                HStack(spacing: 5) {
                    Text(track.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(verbatim: "·")
                        .foregroundStyle(.tertiary)
                    Text(track.artistName)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - The range's first track

/// The track Spotify put first: its cover at size, its name over its artist and album, and the
/// play it is there for. One card leads the page, as a detail page's header leads its own.
private struct FeaturedTrackCard: View {
    let track: Track

    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(\.appAccent) private var accent
    @State private var isHovering = false

    private static let artSize: CGFloat = 104
    private static let artworkShape = AnyShape(.rect(cornerRadius: 10))

    var body: some View {
        HStack(spacing: 18) {
            Artwork(
                images: track.images,
                size: Self.artSize,
                shape: Self.artworkShape,
                symbol: "music.note",
                symbolFont: .system(size: 34),
                shadowRadius: 9,
            )
            .overlay(alignment: .topLeading) {
                RankBadge(rank: 1)
                    .padding(7)
                    .allowsHitTesting(false)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(track.name)
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(2)

                Text(track.artistName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(track.durationFormatted)
                        .monospacedDigit()
                    if let album = track.albumName, !album.isEmpty {
                        Text(verbatim: "·")
                        Text(album)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
            }

            Spacer(minLength: 12)

            Button(action: play) {
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .help("action.play")
            .accessibilityLabel("action.play")
        }
        .padding(14)
        .glassCard(cornerRadius: 16, tint: isHovering ? accent.opacity(0.10) : nil)
        .contentShape(.rect(cornerRadius: 16))
        .onHover { isHovering = $0 }
        .onTapGesture(perform: play)
        .opacity(track.isPlayable ? 1 : 0.5)
        .help(ifAny: track.unplayableMessage)
    }

    private func play() {
        if let message = track.unplayableMessage {
            playbackViewModel.errorMessage = message
            return
        }
        Task { await playbackViewModel.play(uri: track.uri) }
    }
}

// MARK: - Rows

/// The places under the first, two or three to a line on a wide page: one card of rows, each
/// carrying its rank. Nine rows in one column made a page of scrolling; a grid of them reads at
/// a glance and leaves the shelves above the fold.
private struct StatsTrackGrid: View {
    let tracks: [Track]

    /// The place the second track holds, which is what the row above the grid took: the grid
    /// counts on from it.
    private static let firstRank = 2

    private static let columns = [GridItem(.adaptive(minimum: 300), spacing: 4, alignment: .leading)]

    var body: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 2) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                StatsTrackRow(track: track, rank: Self.firstRank + index)
            }
        }
        .padding(6)
        .glassCard(cornerRadius: 16)
    }
}

/// One of the most played tracks: its rank, its cover, and the play it is there for.
private struct StatsTrackRow: View {
    let track: Track
    let rank: Int

    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @State private var isHovering = false

    private static let artSize: CGFloat = 40
    private static let artworkShape = AnyShape(.rect(cornerRadius: 5))

    var body: some View {
        HStack(spacing: 10) {
            // The places at the top carry the accent; the rest are a quiet column.
            Text(rank, format: .number)
                .font(.callout.weight(rank <= 3 ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(rank <= 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))
                .frame(width: 18, alignment: .trailing)

            // The cover stays; on hover the play glyph sits over it, as the song lists do.
            Artwork(
                images: track.images,
                size: Self.artSize,
                shape: Self.artworkShape,
                symbol: "music.note",
                symbolFont: .system(size: 14),
            )
            .overlay {
                if isHovering {
                    Button(action: play) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: Self.artSize, height: Self.artSize)
                            .background(.black.opacity(0.38), in: Self.artworkShape)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("action.play")
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(track.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(track.artistName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(track.durationFormatted)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(isHovering ? 0.06 : 0), in: .rect(cornerRadius: 9))
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .onTapGesture(perform: play)
        .opacity(track.isPlayable ? 1 : 0.5)
        .help(ifAny: track.unplayableMessage)
    }

    private func play() {
        if let message = track.unplayableMessage {
            playbackViewModel.errorMessage = message
            return
        }
        Task { await playbackViewModel.play(uri: track.uri) }
    }
}

// MARK: - Ranked cards

/// An artist with its place in the range.
private struct RankedArtist: Identifiable {
    let rank: Int
    let artist: Artist

    var id: String { artist.id }
}

/// An album with its place in the range.
private struct RankedAlbum: Identifiable {
    let rank: Int
    let album: SpotifyStatsService.AlbumTally

    var id: String { album.id }
}

private struct RankedArtistCard: View {
    let ranked: RankedArtist
    var size = Artwork.cardSize

    var body: some View {
        ArtistCard(artist: ranked.artist, size: size)
            .overlay(alignment: .topLeading) {
                RankBadge(rank: ranked.rank)
                    .padding(8)
                    .allowsHitTesting(false)
            }
    }
}

private struct RankedAlbumCard: View {
    let ranked: RankedAlbum
    var size = Artwork.cardSize

    var body: some View {
        AlbumCard(
            id: ranked.album.id,
            name: ranked.album.name,
            subtitle: localizedNumberString("stats.album.tracks", ranked.album.trackCount),
            images: ranked.album.images,
            size: size,
        )
        .overlay(alignment: .topLeading) {
            RankBadge(rank: ranked.rank)
                .padding(8)
                .allowsHitTesting(false)
        }
    }
}

/// The place a cover holds in the range: the accent for the three at the top, a dark pill after.
private struct RankBadge: View {
    let rank: Int

    @Environment(\.appAccent) private var accent

    var body: some View {
        Text(verbatim: "\(rank)")
            .font(.caption.bold())
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                rank <= 3 ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.black.opacity(0.55)),
                in: .capsule,
            )
    }
}

// MARK: - Weeks bar chart

/// A compact bar chart of weekly play counts, most recent on the right.
private struct WeeksChart: View {
    let weeks: [PlayHistoryService.Week]
    let store: AppStore

    @Environment(\.appAccent) private var accent

    private let barWidth: CGFloat = 38
    private let maxHeight: CGFloat = 104

    var body: some View {
        let sorted = weeks.sorted { $0.start < $1.start }
        let peak = sorted.map(\.plays).max() ?? 1

        HStack(alignment: .bottom, spacing: 8) {
            ForEach(sorted) { week in
                let fraction = CGFloat(week.plays) / CGFloat(max(peak, 1))
                let isLatest = week.id == sorted.last?.id

                VStack(spacing: 5) {
                    // Every bar carries its count; the tooltip names the top track.
                    Text(week.plays, format: .number)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isLatest ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))

                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isLatest ? AnyShapeStyle(accentGradient) : AnyShapeStyle(Color.primary.opacity(0.16)))
                        .frame(width: barWidth, height: max(6, maxHeight * fraction))
                        .help(barHelp(week))

                    Text(weekShort(week.start))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .frame(width: barWidth)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                // The bars share the card's width rather than bunching at its left edge, which
                // is what a chart of eight weeks in a wide window otherwise does.
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The current week's bars: the page's accent, fading toward its base.
    private var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accent.opacity(0.85), accent.opacity(0.45)],
            startPoint: .top,
            endPoint: .bottom,
        )
    }

    /// "Nov 23" label for the bar.
    private func weekShort(_ start: Date) -> String {
        start.formatted(.dateTime.day().month(.abbreviated))
    }

    /// Tooltip: "23. – 29. Nov · 42 plays · Top: Song Name".
    private func barHelp(_ week: PlayHistoryService.Week) -> String {
        let end = Calendar.current.date(byAdding: .day, value: 6, to: week.start) ?? week.start
        let range = "\(week.start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
        let topName = week.topTrackId.flatMap { store.tracks[$0]?.name }
        if let name = topName {
            return "\(range) · \(week.plays) plays · \(name)"
        }
        return "\(range) · \(week.plays) plays"
    }
}

// MARK: - Ranges

private extension TopContentRange {
    /// The start page's own range titles: the same three windows, named once.
    var statsTitleKey: LocalizedStringKey {
        switch self {
        case .short: "home.range.short"
        case .mid: "home.range.mid"
        case .long: "home.range.long"
        }
    }
}
