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
struct StatsView: View {
    @Environment(AppStore.self) private var store
    @Environment(SpotifyStatsService.self) private var statsService
    @Environment(PlayHistoryService.self) private var history

    /// Kept across launches, as the start page's own range is.
    @AppStorage("statsRange") private var range: TopContentRange = .short
    /// The probe page, which asks the phone app's own stats service.
    @State private var showProbe = false

    /// How many rows the track list holds; the rest of Spotify's fifty are a scroll of covers.
    private static let trackLimit = 10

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

    /// The page's band: its name, the range picker and the minutes this app has heard this
    /// month, tinted by the range's top track. No account identity — the page is always about
    /// the signed-in account.
    private var hero: some View {
        let minutes = history.minutesThisMonth { store.tracks[$0]?.durationMs }
        let topTrack = statsService.page(for: range).flatMap {
            $0.trackIds.first.flatMap { store.tracks[$0] }
        }

        return HeroBand(tintSource: topTrack?.images) {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("nav.stats")
                        .font(.system(size: 32, weight: .bold))
                    Text("stats.via")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    rangePicker
                        .padding(.top, 14)
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 10) {
                    if minutes > 0 {
                        minutesTile(minutes)
                    }

                    // A diagnostic, not a feature: the phone app's stats service, asked from here.
                    Button {
                        showProbe = true
                    } label: {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("stats.probe.open")
                }
            }
        }
        .sheet(isPresented: $showProbe) {
            StatsProbeView()
        }
    }

    /// What this Mac has heard this month, as a tile in the band: the number over what it counts.
    private func minutesTile(_ minutes: Int) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(verbatim: "\(minutes)")
                .font(.system(size: 28, weight: .bold).monospacedDigit())
            Text("stats.month.label")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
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

    // MARK: - Top Tracks

    private func topTracksSection(_ page: SpotifyStatsService.Page) -> some View {
        let tracks = page.trackIds.prefix(Self.trackLimit).compactMap { store.tracks[$0] }

        return LazyVStack(alignment: .leading, spacing: 0) {
            SectionHeader(Text("stats.top_tracks"))

            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    StatsTrackRow(track: track, rank: index + 1)

                    if index < tracks.count - 1 {
                        // A hairline from the artwork's edge, as the song lists draw theirs.
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 1)
                            .padding(.leading, 48)
                            .padding(.trailing, 18)
                    }
                }
            }
            .padding(.vertical, 6)
            .glassCard(cornerRadius: 14)
            .padding(.horizontal, 28)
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
                CardRow(items: ranked) { RankedArtistCard(ranked: $0) }
            }
        }
    }

    // MARK: - Top Albums

    private func topAlbumsSection(_ page: SpotifyStatsService.Page) -> some View {
        let ranked = page.albums.enumerated()
            .map { RankedAlbum(rank: $0 + 1, album: $1) }

        return LazyVStack(alignment: .leading, spacing: 0) {
            if !ranked.isEmpty {
                SectionHeader(Text("stats.top_albums"))
                CardRow(items: ranked) { RankedAlbumCard(ranked: $0) }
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
                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .foregroundStyle(.secondary)
                            Text("stats.week.top")
                            Text(latestTop.name)
                                .fontWeight(.medium)
                                .lineLimit(1)
                            Text(verbatim: "·")
                                .foregroundStyle(.tertiary)
                            Text(latestTop.artistName)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .font(.caption)
                    }
                }
                .padding(16)
                .glassCard(cornerRadius: 14)
                .padding(.horizontal, 28)
            }
        }
    }
}

// MARK: - Rows

/// One of the most played tracks: its rank, its cover, and the play it is there for.
private struct StatsTrackRow: View {
    let track: Track
    let rank: Int

    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @State private var isHovering = false

    private static let artworkShape = AnyShape(.rect(cornerRadius: 5))

    var body: some View {
        HStack(spacing: 12) {
            // The places at the top carry the accent; the rest are a quiet column.
            Text(rank.description)
                .font(.callout.weight(rank <= 3 ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(rank <= 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))
                .frame(width: 18, alignment: .trailing)

            // The cover stays; on hover the play glyph sits over it, as the song lists do.
            Artwork(
                images: track.images,
                size: 44,
                shape: Self.artworkShape,
                symbol: "music.note",
                symbolFont: .system(size: 15),
            )
            .overlay {
                if isHovering {
                    Button(action: play) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.38), in: Self.artworkShape)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("action.play")
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .font(.body.weight(.medium))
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
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isHovering ? Color.primary.opacity(0.05) : Color.clear, in: .rect(cornerRadius: 10))
        .padding(.horizontal, 6)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .onTapGesture(perform: play)
        .help("action.play")
    }

    private func play() {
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

    var body: some View {
        ArtistCard(artist: ranked.artist)
            .overlay(alignment: .topLeading) {
                RankBadge(rank: ranked.rank)
                    .padding(8)
                    .allowsHitTesting(false)
            }
    }
}

private struct RankedAlbumCard: View {
    let ranked: RankedAlbum

    var body: some View {
        AlbumCard(
            id: ranked.album.id,
            name: ranked.album.name,
            subtitle: localizedNumberString("stats.album.tracks", ranked.album.trackCount),
            images: ranked.album.images,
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

    private let barWidth: CGFloat = 36
    private let maxHeight: CGFloat = 96

    var body: some View {
        let sorted = weeks.sorted { $0.start < $1.start }
        let peak = sorted.map(\.plays).max() ?? 1

        HStack(alignment: .bottom, spacing: 8) {
            ForEach(sorted) { week in
                let fraction = CGFloat(week.plays) / CGFloat(peak)
                let isLatest = week.id == sorted.last?.id

                VStack(spacing: 4) {
                    // Every bar carries its count; the tooltip names the top track.
                    Text(verbatim: "\(week.plays)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(isLatest ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))

                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isLatest ? AnyShapeStyle(accentGradient) : AnyShapeStyle(Color.primary.opacity(0.18)))
                        .frame(width: barWidth, height: max(8, maxHeight * fraction))
                        .overlay(alignment: .bottom) {
                            if isLatest {
                                // A hairline foot, so the current week reads as "now".
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(.tint)
                                    .frame(width: barWidth, height: 2)
                                    .offset(y: 4)
                            }
                        }
                        .help(barHelp(week))

                    Text(weekShort(week.start))
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .frame(width: barWidth)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
