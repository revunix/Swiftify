//
//  PlaylistCache.swift
//  Swiftify
//
//  Playlists whose tracks were fetched before, kept on this Mac, so a page opens at once.
//

import Foundation

/// Playlist contents as they were last fetched, in one document in Application Support.
///
/// **What the store holds, this holds too.** The store is memory-only, so without this the first
/// visit to a playlist after every launch is a request and a spinner. A hit is applied through
/// `AppStore.setPlaylistTracks`, the same entry a fetch uses, so the page that draws it cannot
/// tell the two apart. `PlaylistService` then checks the copy against Spotify behind the page
/// and replaces it only if it changed.
///
/// The document is one JSON blob rewritten on a debounce: opening a playlist and quitting costs
/// one write, not one per visit. Entries are bounded by `limit`, oldest use first out.
@MainActor
@Observable
final class PlaylistCache {
    static let shared = PlaylistCache()

    /// How many playlists are kept. A library larger than this still opens its most recent
    /// ones without a request; the rest are fetched and then join the cache.
    static let limit = 200

    /// One playlist and the tracks its items name, as of `lastUsedAt`.
    struct Entry: Codable {
        var playlist: Playlist
        var tracks: [Track]
        /// When the entry was written or last opened — the order eviction removes in.
        var lastUsedAt: Date
    }

    /// The document's own shape, so a version the code no longer understands is discarded rather
    /// than misread. The cache is disposable: losing it costs one fetch per playlist.
    private struct Document: Codable {
        var version: Int
        var entries: [String: Entry]
    }

    private static let version = 1
    private static let saveDelay = Duration.seconds(1.5)

    /// Nil keeps the cache in memory, for the tests, which must not write the app's document.
    private let fileURL: URL?

    private(set) var entries: [String: Entry]

    /// What the document occupies on disk, as the settings row shows it. Published rather than
    /// read from the file each time, so the row updates when a debounced write lands.
    private(set) var sizeInBytes: Int

    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(fileURL: URL? = PlaylistCache.defaultURL) {
        self.fileURL = fileURL
        sizeInBytes = fileURL.flatMap(Self.fileSize) ?? 0

        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let document = try? JSONDecoder().decode(Document.self, from: data),
           document.version == Self.version
        {
            entries = document.entries
        } else {
            entries = [:]
        }
    }

    /// `~/Library/Application Support/Swiftify/playlist-cache.json`, beside the play history.
    nonisolated static var defaultURL: URL? {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Swiftify", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            debugLog("PlaylistCache", "Cache directory unavailable: \(error)")
            return nil
        }
        return directory.appending(path: "playlist-cache.json")
    }

    /// What is held for a playlist, if anything. Reading marks the entry as used, which is what
    /// keeps eviction to the playlists nobody has opened lately.
    func entry(for playlistId: String) -> Entry? {
        guard var entry = entries[playlistId] else { return nil }

        entry.lastUsedAt = Date()
        entries[playlistId] = entry
        scheduleSave()
        return entry
    }

    /// Keeps a playlist that was just fetched. Only a loaded one: a summary from the library
    /// list says nothing about tracks, and storing it would let an empty entry answer for them.
    func store(_ playlist: Playlist, tracks: [Track], at date: Date = Date()) {
        guard playlist.tracksLoaded else { return }

        entries[playlist.id] = Entry(playlist: playlist, tracks: tracks, lastUsedAt: date)
        evictOverflow()
        scheduleSave()
    }

    func clear() {
        saveTask?.cancel()
        saveTask = nil
        entries = [:]
        sizeInBytes = 0

        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    /// Writes what is pending now. The debounce is short enough for a quit to lose at most the
    /// playlist being closed; tests call this instead of waiting.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        save()
    }

    nonisolated private static func fileSize(of fileURL: URL) -> Int? {
        try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }

    private func evictOverflow() {
        guard entries.count > Self.limit else { return }

        let overflow = entries.count - Self.limit
        let oldest = entries
            .sorted { $0.value.lastUsedAt < $1.value.lastUsedAt }
            .prefix(overflow)

        for (playlistId, _) in oldest {
            entries[playlistId] = nil
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        guard let fileURL else { return }

        do {
            let document = Document(version: Self.version, entries: entries)
            let data = try JSONEncoder().encode(document)
            try data.write(to: fileURL, options: .atomic)
            sizeInBytes = data.count
        } catch {
            debugLog("PlaylistCache", "Cache not written: \(error)")
        }
    }
}
