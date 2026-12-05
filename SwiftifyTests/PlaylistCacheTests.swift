//
//  PlaylistCacheTests.swift
//  SwiftifyTests
//
//  Playlists kept on this Mac, and the page that opens from them before the network answers.
//

import Foundation
@testable import Swiftify
import Testing

/// A playlist as a successful fetch leaves it: items, durations, and the loaded flag.
@MainActor
private func loadedPlaylist(
    id: String,
    uids: [String],
    trackId: String = "t1",
) -> Playlist {
    var playlist = playlist(id: id)
    playlist.items = uids.map {
        PlaylistItem(uid: $0, trackId: trackId, addedAt: Date(timeIntervalSince1970: 1_000_000))
    }
    playlist.totalDurationMs = 180_000
    playlist.tracksLoaded = true
    return playlist
}

private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "playlist-cache-\(UUID().uuidString).json")
}

/// A `fetchPlaylist` payload naming the uids and tracks a page should show.
private func playlistPayload(
    id: String,
    name: String = "Mix",
    entries: [(uid: String, trackId: String)],
) -> Data {
    let items = entries.map { entry in
        """
        {"uid":"\(entry.uid)","itemV2":{"data":{"uri":"spotify:track:\(entry.trackId)",
          "name":"\(entry.trackId)","trackDuration":{"totalMilliseconds":1000}}}}
        """
    }.joined(separator: ",")

    return Data("""
    {"data":{"playlistV2":{"__typename":"Playlist","uri":"spotify:playlist:\(id)","name":"\(name)",
      "ownerV2":{"data":{"__typename":"User","username":"owner","name":"Owner","uri":"spotify:user:owner"}},
      "content":{"totalCount":\(entries.count),"items":[\(items)]}}}}
    """.utf8)
}

@MainActor
struct PlaylistCacheTests {
    /// The point of the document: what a page needs is still there after a new launch.
    @Test func `a written playlist comes back with its items and tracks`() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }

        let original = loadedPlaylist(id: "p1", uids: ["a", "b"])
        let first = PlaylistCache(fileURL: file)
        first.store(original, tracks: [track(id: "t1")])
        first.flush()
        #expect(first.sizeInBytes > 0)

        let second = PlaylistCache(fileURL: file)
        #expect(second.sizeInBytes == first.sizeInBytes)
        let entry = try #require(second.entry(for: "p1"))

        #expect(entry.playlist == original)
        #expect(entry.playlist.items.map(\.uid) == ["a", "b"])
        #expect(entry.tracks.map(\.id) == ["t1"])
        #expect(entry.playlist.tracksLoaded)
    }

    @Test func `clearing leaves no document behind`() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }

        let cache = PlaylistCache(fileURL: file)
        cache.store(loadedPlaylist(id: "p1", uids: ["a"]), tracks: [track(id: "t1")])
        cache.flush()
        #expect(FileManager.default.fileExists(atPath: file.path))

        cache.clear()

        #expect(cache.entries.isEmpty)
        #expect(cache.entry(for: "p1") == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Bounded, and the playlists nobody has opened lately are the ones that go.
    @Test func `the cache keeps the most recently used playlists`() {
        let cache = PlaylistCache(fileURL: nil)
        let start = Date(timeIntervalSince1970: 1_000_000)

        for index in 0 ..< PlaylistCache.limit + 5 {
            cache.store(
                loadedPlaylist(id: "p\(index)", uids: ["uid\(index)"]),
                tracks: [track(id: "t\(index)")],
                at: start.addingTimeInterval(Double(index)),
            )
        }

        #expect(cache.entries.count == PlaylistCache.limit)
        #expect(cache.entries["p0"] == nil)
        #expect(cache.entries["p4"] == nil)
        #expect(cache.entries["p5"] != nil)
        #expect(cache.entries["p\(PlaylistCache.limit + 4)"] != nil)
    }
}

@MainActor
struct PlaylistCacheServiceTests {
    /// A cached playlist is drawn from this Mac's copy, and the request that checks it starts
    /// only after the page already has its rows.
    @Test func `a cached playlist opens before the network is asked`() async throws {
        let cache = PlaylistCache(fileURL: nil)
        cache.store(loadedPlaylist(id: "p1", uids: ["a"]), tracks: [track(id: "t1")])

        let requests = Tally()
        let store = AppStore()
        let service = PlaylistService(
            store: store,
            partnerAPI: partnerAPI { _ in
                requests.increment()
                return (playlistPayload(id: "p1", entries: [("a", "t1")]), httpResponse(200))
            },
            cache: cache,
        )

        try await service.ensurePlaylistLoaded(playlistId: "p1")

        // Before the refresh task has had a turn: the page is complete, and nothing was asked.
        #expect(store.playlists["p1"]?.items.map(\.uid) == ["a"])
        #expect(store.tracks["t1"] != nil)
        #expect(requests.count == 0)

        try await waitUntil { requests.count == 1 }
    }

    /// The cached copy is a starting point, not the truth: a changed uid list replaces the rows
    /// the page is showing without a second visit.
    @Test func `a changed uid list replaces the cached rows`() async throws {
        let cache = PlaylistCache(fileURL: nil)
        cache.store(loadedPlaylist(id: "p1", uids: ["a", "b"]), tracks: [track(id: "t1")])

        let store = AppStore()
        let service = PlaylistService(
            store: store,
            partnerAPI: partnerAPI { _ in
                (playlistPayload(id: "p1", entries: [("a", "t1"), ("c", "t2")]), httpResponse(200))
            },
            cache: cache,
        )

        try await service.ensurePlaylistLoaded(playlistId: "p1")
        #expect(store.playlists["p1"]?.items.map(\.uid) == ["a", "b"])

        try await waitUntil { store.playlists["p1"]?.items.map(\.uid) == ["a", "c"] }
        #expect(store.tracks["t2"] != nil)
    }

    /// What a fetch lands is what the next launch reads.
    @Test func `a fetched playlist is kept for the next launch`() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }

        let cache = PlaylistCache(fileURL: file)
        let service = PlaylistService(
            store: AppStore(),
            partnerAPI: partnerAPI { _ in
                (playlistPayload(id: "p1", entries: [("a", "t1"), ("b", "t2")]), httpResponse(200))
            },
            cache: cache,
        )

        try await service.ensurePlaylistLoaded(playlistId: "p1")
        cache.flush()

        let nextLaunch = PlaylistCache(fileURL: file)
        let entry = try #require(nextLaunch.entry(for: "p1"))
        #expect(entry.playlist.items.map(\.uid) == ["a", "b"])
        #expect(entry.tracks.map(\.id) == ["t1", "t2"])
    }
}
