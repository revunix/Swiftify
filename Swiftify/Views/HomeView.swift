//
//  HomeView.swift
//  Swiftify
//
//  The start page: a featured band over shelves of covers, then the listener's own charts.
//

import SwiftUI

/// Home, in Music's shape: one featured band, then Spotify's own shelves as rows of large covers,
/// then the top tracks and artists over a range and the library's playlists.
///
/// **The shelves are Spotify's `home` response, whole.** The page used to draw one of them, the
/// contexts last played, beside the charts; the rest — mixes, radio, "More like …" — are what a
/// music client's home is made of, and they arrive with entities already in the store. The
/// untitled ones are dropped: Spotify answers with a heading-less "shorts" shelf, and a row of
/// covers with nothing above it reads as a bug rather than as a section. The rest are one row per
/// heading category (`HomeShelfRows`), and the contexts last played come first, as Music's own
/// home leads with what was played last.
struct HomeView: View {
    @Environment(AppStore.self) private var store
    @Environment(HomeService.self) private var homeService
    @Environment(PlaylistService.self) private var playlistService
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    /// The top tracks' range, kept across launches.
    @AppStorage("startpageTopTracksRange") private var range: TopContentRange = .mid
    @State private var topContentFailed = false

    /// How many playlists the row shows; "Alle anzeigen" opens the rest.
    private static let playlistLimit = 9
    /// Music's cover cards: five fill a wide window, and the sixth peeks in from the edge.
    private static let cardSize: CGFloat = 210

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let featured = featuredItem {
                    HomeFeaturedBanner(item: featured)
                        .padding(.horizontal, 28)
                        .padding(.top, 12)
                }

                ForEach(shelves) { section in
                    SectionHeader(sectionTitle(for: section))
                    CardRow(items: section.items) { item in
                        card(for: item, in: section)
                    }
                }

                SectionHeader(title: Text("home.top_tracks")) {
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
                    // Never focused: a focused control takes the space bar, which plays and
                    // pauses.
                    .focusable(false)
                }
                topTracks

                if !topArtists.isEmpty {
                    SectionHeader(Text("home.top_artists"))
                    CardRow(items: topArtists) { artist in
                        ArtistCard(artist: artist, size: Self.cardSize)
                    }
                }

                if !playlists.isEmpty {
                    SectionHeader(title: Text("home.your_playlists")) {
                        Button("home.show_all") {
                            navigationCoordinator.selectNavigationItem(.playlists)
                        }
                        .buttonStyle(.link)
                    }
                    CardRow(items: playlists) { playlist in
                        PlaylistCard(playlist: playlist, subtitle: subtitle(for: playlist), size: Self.cardSize)
                    }
                }

                if store.homeSections.isEmpty, store.topContent.isEmpty {
                    placeholder
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable {
            await homeService.refresh()
        }
        // The library's playlists, which otherwise load only when Playlists opens.
        .task {
            if !store.playlistsPagination.isLoaded {
                try? await playlistService.loadUserPlaylists()
            }
        }
        // Tracks and artists, both over the picker's range.
        .task(id: range) {
            await loadTopContent()
        }
    }

    // MARK: - Shelves

    /// The page's rows: Spotify's shelves, one per heading category, the contexts last played
    /// first.
    private var shelves: [HomeSection] {
        HomeShelfRows.rows(from: store.homeSections)
    }

    /// **Spotify's own heading, except for the recents shelf.** Spotify localizes a shelf's title
    /// to the account's language, but the same shelf answers as "Zuletzt", "Recents" and
    /// "Zuletzt gehört" depending on which client asked; the app's key names it the same way
    /// every time.
    private func sectionTitle(for section: HomeSection) -> Text {
        section.isRecentlyPlayed ? Text("home.recently_played") : Text(section.title ?? "")
    }

    /// The banner's subject: the first cover on the page, which is the context Spotify would have
    /// played next. An artist has no page the banner can open, so it is passed over, and so is the
    /// DJ's shelf: its card starts playback rather than opening a page, and a banner that plays is
    /// not what the band is for.
    private var featuredItem: HomeItem? {
        shelves.lazy.filter { !$0.isYourDJ }.flatMap(\.items).first { item in
            switch item {
            case .album, .playlist: true
            case .artist: false
            }
        }
    }

    /// Loads the picker's range, and remembers when that left it absent: a failed load stores
    /// nothing, and the section would otherwise wait forever.
    private func loadTopContent() async {
        topContentFailed = false
        await homeService.loadTopContent(range: range)
        // A load superseded by another range's leaves the state to that one.
        guard !Task.isCancelled else { return }
        topContentFailed = store.topContent[range] == nil
    }

    // MARK: - Cards

    /// An id with no entity draws nothing: the shelf is stored as ids, and a card cannot be drawn
    /// from one alone. A playlist on the DJ's shelf is the one card that plays instead of opening.
    @ViewBuilder
    private func card(for item: HomeItem, in section: HomeSection) -> some View {
        switch item {
        case let .album(id):
            if let album = store.albums[id] {
                AlbumCard(album: album, size: Self.cardSize)
            }
        case let .playlist(id):
            if let playlist = store.playlists[id] {
                if section.isYourDJ {
                    YourDJCard(playlist: playlist, size: Self.cardSize)
                } else {
                    PlaylistCard(playlist: playlist, subtitle: subtitle(for: playlist), size: Self.cardSize)
                }
            }
        case let .artist(id):
            if let artist = store.artists[id] {
                ArtistCard(artist: artist, size: Self.cardSize)
            }
        }
    }

    // MARK: - Top tracks

    /// One range as a glass button; the selected one gets the prominent style, which the header
    /// applies.
    private func rangeButton(_ option: TopContentRange) -> some View {
        Button {
            range = option
        } label: {
            Text(option.titleKey)
                .font(.callout)
                .padding(.horizontal, 10)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .help(option.titleKey)
    }

    private var topTrackList: [Track] {
        (store.topContent[range]?.trackIds ?? []).compactMap { store.tracks[$0] }
    }

    private var topArtists: [Artist] {
        (store.topContent[range]?.artistIds ?? []).compactMap { store.artists[$0] }
    }

    @ViewBuilder
    private var topTracks: some View {
        let tracks = topTrackList
        if topContentFailed {
            HStack {
                Text("home.top_content_failed")
                    .foregroundStyle(.secondary)
                Button("action.try_again") {
                    Task { await loadTopContent() }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 60)
        } else if store.topContent[range] == nil {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 2) {
                ForEach(tracks.enumerated(), id: \.element.id) { index, track in
                    TopTrackRow(rank: index + 1, track: track)
                        .onTapGesture(count: 2) {
                            play(tracks, from: index)
                        }
                }
            }
            .padding(.horizontal, 28)
        }
    }

    /// Plays the top tracks as a list, from the one double-clicked. One Spotify will not play
    /// starts nothing, as in every list.
    private func play(_ tracks: [Track], from index: Int) {
        if let message = tracks[index].unplayableMessage {
            playbackViewModel.errorMessage = message
            return
        }
        Task {
            await playbackViewModel.playTracks(tracks[index...].map(\.uri))
        }
    }

    // MARK: - Playlists

    private var playlists: [Playlist] {
        store.userPlaylistIds.prefix(Self.playlistLimit).compactMap { store.playlists[$0] }
    }

    /// Its owner. The handoff gives the listener's own playlists their track count, which the
    /// library and the home page do not name: they record an unknown count as 0.
    private func subtitle(for playlist: Playlist) -> String {
        localizedTextString("metadata.by_owner", playlist.ownerName)
    }

    // MARK: - Empty

    /// Loading, failure and "Spotify sent nothing" share a frame rather than three blocks.
    private var placeholder: some View {
        Group {
            if store.homeIsLoading {
                ProgressView()
            } else if let error = store.homeErrorMessage {
                ContentUnavailableView {
                    Label("startpage.error", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("action.try_again") {
                        Task { await homeService.refresh() }
                    }
                }
            } else {
                ContentUnavailableView(
                    "startpage.empty",
                    systemImage: "house",
                    description: Text("startpage.empty.description"),
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}

// MARK: - The DJ

/// The page's one card that starts a context instead of opening a page.
///
/// **The DJ is not a page, and has no track list to show.** Its context is a playlist the server
/// fills as it plays — narration segments included — which is why Spotify's clients start it where
/// a card otherwise navigates: the desktop app marks the DJ's library row `playInsteadOfNavigating`
/// for the same reason. What runs is the ordinary play command, to the device the player bar names,
/// which is Soloist unless a speaker was picked: Spotify's own engine is what resolves the DJ's
/// session and speaks its narration.
private struct YourDJCard: View {
    let playlist: Playlist
    var size = Artwork.cardSize

    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @State private var showsDJRequest = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                Task { await playbackViewModel.play(uri: playlist.uri) }
            } label: {
                VStack(spacing: 8) {
                    Artwork.card(playlist.images, size: size, symbol: "dot.radiowaves.left.and.right")
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(9)
                                .background(.regularMaterial, in: .circle)
                                .padding(8)
                        }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.name)
                            .font(.headline)
                            .lineLimit(1)
                        if let subtitle {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: size, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

            Button {
                showsDJRequest = true
            } label: {
                Image(systemName: "text.bubble")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(7)
                    .background(.regularMaterial, in: .circle)
            }
            .buttonStyle(.plain)
            .padding(8)
            .help("dj.ask_title")
            .accessibilityLabel("dj.ask_title")
        }
        .sheet(isPresented: $showsDJRequest) {
            DJRequestSheet()
        }
    }

    /// What the shelf says under the name. Spotify sends "DJ" as both for the DJ, and a line
    /// repeating the name is not worth drawing.
    private var subtitle: String? {
        guard let description = playlist.description, !description.isEmpty, description != playlist.name else {
            return nil
        }
        return description
    }
}

// MARK: - The page's rows

/// Spotify's shelves as the page draws them: one row per heading category.
///
/// **The page arrives exploded.** `home` sends a shelf per item, several of them under one
/// heading — 30 shelves carried 13 one-card ones, "Made for you" four times — and a shelf about
/// one artist names it at the end of its heading ("More like Dr Donk", "For fans of
/// Lekkerfaces"), so a whole category becomes a column of one-card rows. Shelves sharing a
/// heading are one row, and so are those whose headings differ only by that name: the covers say
/// whose they are.
enum HomeShelfRows {
    /// The rows to draw, in the order the page first showed them, with the contexts last played
    /// first when the response has them.
    static func rows(from sections: [HomeSection]) -> [HomeSection] {
        // The DJ's shelf is kept even without a heading: it is the only way to start the DJ, and
        // its card is named for it either way.
        let rows = merged(sections.filter { $0.isYourDJ || !($0.title ?? "").isEmpty })
        guard let index = rows.firstIndex(where: \.isRecentlyPlayed) else { return rows }

        var ordered = rows
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }

    private static func merged(_ sections: [HomeSection]) -> [HomeSection] {
        struct Row {
            let key: String
            var title: String
            var items: [HomeItem]
            let isRecentlyPlayed: Bool
            let isYourDJ: Bool
        }

        var rows: [Row] = []
        for section in sections {
            let title = section.title ?? ""
            // Its own key, so a shelf Spotify happens to title "DJ" cannot merge with it: what
            // differs between the two cards is the action, not only the heading.
            let key = section.isYourDJ ? "your:dj" : category(of: title)

            guard let index = rows.firstIndex(where: { $0.key == key }) else {
                rows.append(Row(
                    key: key,
                    title: title,
                    items: section.items,
                    isRecentlyPlayed: section.isRecentlyPlayed,
                    isYourDJ: section.isYourDJ,
                ))
                continue
            }

            // The same entity can sit on two shelves Spotify split by kind; a row shows it once.
            for item in section.items where !rows[index].items.contains(item) {
                rows[index].items.append(item)
            }
            // The heading it came in with named one artist; the row takes the shared part instead.
            if rows[index].title != key {
                rows[index].title = key + " …"
            }
        }

        return rows.map {
            // Keyed by the category rather than by a Spotify section: a row can be several of them,
            // and the key is what survives a refresh of the page.
            HomeSection(
                id: "shelf:\($0.key)",
                title: $0.title,
                items: $0.items,
                isRecentlyPlayed: $0.isRecentlyPlayed,
                isYourDJ: $0.isYourDJ,
            )
        }
    }

    /// The part of a heading its siblings share: the name at its end taken off, when what is left
    /// still ends in a lowercase word.
    ///
    /// "More like Dr Donk" and "More like Digital Mindz" become "More like"; "For fans of …"
    /// likewise. A heading whose trailing words are capitalized for their own reason — "It's New
    /// Music Friday!" — keeps its whole self, so the guess cannot join two shelves Spotify meant
    /// apart. And "Made for you" is not joined to "Made For revunix", whose name is not
    /// capitalized.
    static func category(of title: String) -> String {
        let words = title.split(separator: " ")
        var shared = words
        while shared.count > 1, let last = shared.last, last.first?.isUppercase == true {
            shared.removeLast()
        }

        guard shared.count < words.count,
              let last = shared.last,
              last.first?.isLowercase == true
        else {
            return title
        }
        return shared.joined(separator: " ")
    }
}

// MARK: - Featured banner

/// The page's featured band, as Music's home has one: the cover large at the right on the colour
/// it gives (`CoverPalette`, as a detail page's header does), its name at the left, and the whole
/// band opening what it shows.
private struct HomeFeaturedBanner: View {
    let item: HomeItem

    @Environment(AppStore.self) private var store
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    /// Read from the cover; the band falls back to the theme's own fill until it arrives or if it
    /// cannot be read at all.
    @State private var tint: Color?

    private static let height: CGFloat = 280
    private static let artSize: CGFloat = 220
    private static let artworkShape = AnyShape(.rect(cornerRadius: 10))

    var body: some View {
        if let featured {
            Button(action: open) {
                HStack(spacing: 28) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(featured.name)
                            .font(.system(size: 34, weight: .bold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(featured.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Artwork(
                        images: featured.images,
                        size: Self.artSize,
                        shape: Self.artworkShape,
                        symbol: "music.note",
                        symbolFont: .system(size: 56),
                    )
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, minHeight: Self.height)
                .background(background)
                .clipShape(.rect(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .task(id: featured.images) {
                tint = await CoverPalette.tint(for: featured.images, points: Self.artSize)
            }
        }
    }

    private var background: some View {
        ZStack {
            Rectangle()
                .fill(.quaternary)
            if let tint {
                LinearGradient(
                    colors: [tint.opacity(0.55), tint.opacity(0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing,
                )
            }
        }
    }

    /// What the banner shows. An artist has no page here to open, so it draws nothing.
    private struct Featured {
        let name: String
        let images: ImageSet
        let detail: String
    }

    private var featured: Featured? {
        switch item {
        case let .album(id):
            store.albums[id].map { Featured(name: $0.name, images: $0.images, detail: $0.artistName) }
        case let .playlist(id):
            store.playlists[id].map {
                Featured(
                    name: $0.name,
                    images: $0.images,
                    detail: localizedTextString("metadata.by_owner", $0.ownerName),
                )
            }
        case .artist:
            nil
        }
    }

    private func open() {
        switch item {
        case let .album(id):
            navigationCoordinator.navigateToAlbumSection(albumId: id)
        case let .playlist(id):
            navigationCoordinator.navigateToPlaylistSection(playlistId: id)
        case .artist:
            break
        }
    }
}

// MARK: - Top track row

/// One of the top tracks: its rank, a 36 pt cover, title over artist, and a separator under it.
private struct TopTrackRow: View {
    let rank: Int
    let track: Track

    var body: some View {
        HStack(spacing: 10) {
            Text(rank, format: .number)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 18, alignment: .trailing)

            Artwork(
                images: track.images,
                size: 36,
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
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) {
            Divider()
        }
        .contentShape(.rect)
        .opacity(track.isPlayable ? 1 : 0.5)
        .help(ifAny: track.unplayableMessage)
    }

    /// Built once rather than on every redraw, as `TrackRow`'s is.
    private static let artworkShape = AnyShape(.rect(cornerRadius: 4))
}

private extension TopContentRange {
    var titleKey: LocalizedStringKey {
        switch self {
        case .short: "home.range.short"
        case .mid: "home.range.mid"
        case .long: "home.range.long"
        }
    }
}
