//
//  SpotifyStatsService.swift
//  Swiftify
//
//  The statistics page's numbers, from Spotify itself.
//

import Foundation

/// What Spotify will say about an account's listening, per range.
///
/// **Spotify gives lists, not counts.** `userTopContent` answers the account's most played tracks
/// and artists over three ranges — four weeks, six months, a year — and nothing in the client's
/// own APIs says how often, for how long, or in which genre. The numbers behind the phone app's
/// listening stats come from a mobile-only service that refuses a desktop client
/// (`PERMISSION_DENIED … product: premium`, measured 2026-12-04 against the app's own request
/// shapes), so this page draws what Spotify does hand out, and the album tally below is the one
/// count it can make for itself: how many of the account's top tracks are on the same album.
@MainActor
@Observable
final class SpotifyStatsService {
    /// An album the top tracks keep coming from, and how many of them do.
    struct AlbumTally: Identifiable, Equatable {
        let id: String
        let name: String
        let images: ImageSet
        let trackCount: Int
    }

    /// One range as the page draws it: ids into the store, and the albums worked out from them.
    struct Page: Equatable {
        let trackIds: [String]
        let artistIds: [String]
        let albums: [AlbumTally]
    }

    /// How many of each Spotify answers for the page. Its default is ten, which the start page
    /// takes; fifty is the most one page lists.
    private static let limit = 50
    /// Albums the page shows, once the top tracks are counted by album.
    private static let albumLimit = 10

    private let store: AppStore
    private let partnerAPI: PartnerAPI

    private(set) var pages: [TopContentRange: Page] = [:]
    private(set) var failures: [TopContentRange: String] = [:]
    /// Ranges with a request running, so a range switched back to does not ask twice.
    private var inFlight: Set<TopContentRange> = []

    init(store: AppStore, partnerAPI: PartnerAPI = PartnerAPI()) {
        self.store = store
        self.partnerAPI = partnerAPI
    }

    var isLoading: Bool { !inFlight.isEmpty }

    func page(for range: TopContentRange) -> Page? { pages[range] }
    func failure(for range: TopContentRange) -> String? { failures[range] }

    /// Loads one range, or leaves it alone once loaded. A failure leaves the range as it was.
    func load(range: TopContentRange, forceRefresh: Bool = false) async {
        if !forceRefresh, pages[range] != nil {
            return
        }
        guard inFlight.insert(range).inserted else { return }
        defer { inFlight.remove(range) }

        do {
            let response = try await partnerAPI.topContent(range: range, limit: Self.limit)
            try Task.checkCancellation()

            let tracks = response.tracks
            let artists = response.artists
            // Only the tracks the store has not got: these name no playability, and would mark a
            // track an album or playlist knows to be unplayable playable again.
            store.upsertTracks(tracks.filter { store.tracks[$0.id] == nil })
            store.upsertArtists(artists)

            failures[range] = nil
            pages[range] = Page(
                trackIds: tracks.map(\.id),
                artistIds: artists.map(\.id),
                albums: Self.albums(from: tracks),
            )
        } catch is CancellationError {
            // A superseded load leaves the range as it was rather than reporting a failure.
        } catch {
            failures[range] = error.localizedDescription
            debugLog("SpotifyStatsService", "\(range.rawValue) failed: \(error)")
        }
    }

    /// Reloads every range already shown, which is what the toolbar's refresh does.
    func refresh() async {
        for range in TopContentRange.allCases where pages[range] != nil || failures[range] != nil {
            await load(range: range, forceRefresh: true)
        }
    }

    /// The albums the tracks come from, most tracks first: the one count Spotify's lists let the
    /// app make. A track whose album Spotify did not name is left out rather than counted under
    /// nothing.
    private static func albums(from tracks: [Track]) -> [AlbumTally] {
        var counts: [String: Int] = [:]
        var albums: [String: AlbumTally] = [:]

        for track in tracks {
            guard let albumId = track.albumId, let name = track.albumName, !name.isEmpty else { continue }
            if let tally = albums[albumId] {
                albums[albumId] = AlbumTally(
                    id: albumId,
                    name: tally.name,
                    images: tally.images,
                    trackCount: tally.trackCount + 1,
                )
            } else {
                albums[albumId] = AlbumTally(
                    id: albumId,
                    name: name,
                    images: track.images,
                    trackCount: 1,
                )
            }
            counts[albumId, default: 0] += 1
        }

        return albums.values
            .sorted {
                $0.trackCount == $1.trackCount
                    ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    : $0.trackCount > $1.trackCount
            }
            .prefix(albumLimit)
            .map { $0 }
    }
}
