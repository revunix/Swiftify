//
//  OfflineDownloads.swift
//  Swiftify
//
//  The offline download manager over the audio cache the fetcher already stores in. A
//  downloaded track is one decrypted file at one quality and format, named from those three,
//  which is exactly what `AudioDiskCache` looks up for playback.
//

import Foundation
import Observation

/// One decrypted track file in the audio cache.
nonisolated struct OfflineCacheEntry: Identifiable, Hashable, Sendable {
    let trackURI: String
    let quality: StreamQuality
    let format: UInt32
    let url: URL
    let fileSize: Int64
    let modified: Date

    var id: String {
        "\(trackURI)-\(quality.cacheToken)-\(format)"
    }

    /// Reads a cache file's track, quality and format back out of its name.
    init?(url: URL, fileSize: Int64, modified: Date) {
        let name = url.lastPathComponent
        let suffix = ".\(AudioDiskCache.fileExtension)"
        guard name.hasSuffix(suffix) else { return nil }
        let stem = String(name.dropLast(suffix.count))
        let parts = stem.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let format = UInt32(parts[2]),
              let quality = Self.quality(forToken: String(parts[1])),
              let trackURI = Self.decodeTrackURI(hex: String(parts[0]))
        else { return nil }

        self.trackURI = trackURI
        self.quality = quality
        self.format = format
        self.url = url
        self.fileSize = fileSize
        self.modified = modified
    }

    /// What the file holds, for the list's secondary text.
    var formatLabel: String {
        switch format {
        case 22: "FLAC 24-bit"
        case 16: "FLAC"
        case 2: "Ogg 320"
        case 1: "Ogg 160"
        case 0: "Ogg 96"
        default: "Format \(format)"
        }
    }

    private static func quality(forToken token: String) -> StreamQuality? {
        [StreamQuality.automatic, .low, .normal, .high, .veryHigh, .lossless]
            .first { $0.cacheToken == token }
    }

    /// The cache names a track by its URI's bytes in hex; this turns that back into the URI.
    private static func decodeTrackURI(hex: String) -> String? {
        guard !hex.isEmpty, hex.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        guard let uri = String(bytes: bytes, encoding: .utf8), !uri.isEmpty else { return nil }
        return uri
    }
}

@MainActor
@Observable
final class OfflineDownloads {
    static let shared = OfflineDownloads()

    let cache: AudioDiskCache

    private(set) var entries: [OfflineCacheEntry] = []
    private(set) var totalBytes: Int64 = 0
    private(set) var downloading: Set<String> = []

    init(cache: AudioDiskCache = AudioDiskCache()) {
        self.cache = cache
        refresh()
    }

    /// Re-reads the cache directory, so the list shows files this session downloaded and files
    /// evicted or removed elsewhere.
    func refresh() {
        let fileManager = FileManager.default
        let urls = (try? fileManager.contentsOfDirectory(
            at: cache.directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles],
        )) ?? []

        var found: [OfflineCacheEntry] = []
        for url in urls where AudioDiskCache.isCacheFile(url) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate ?? .distantPast
            if let entry = OfflineCacheEntry(url: url, fileSize: size, modified: modified) {
                found.append(entry)
            }
        }
        entries = found.sorted { $0.modified > $1.modified }
        totalBytes = entries.reduce(0) { $0 + $1.fileSize }
    }

    func isDownloaded(_ trackURI: String) -> Bool {
        entries.contains { $0.trackURI == trackURI }
    }

    func isDownloading(_ trackURI: String) -> Bool {
        downloading.contains(trackURI)
    }

    /// Fetches and decrypts the track into the shared cache, so the next play is served from disk.
    func download(track: Track) async throws {
        try await download(trackUri: track.uri, name: track.name)
    }

    func download(trackUri: String, name: String) async throws {
        guard AudioDiskCache.isCacheable(trackUri) else {
            throw LocalFileError.storageFailed(String(localized: "offline.error.uncacheable"))
        }
        guard !downloading.contains(trackUri) else { return }
        downloading.insert(trackUri)
        defer { downloading.remove(trackUri) }

        try await LibrespotClient.shared.downloadTrack(uri: trackUri, name: name)
        refresh()
    }

    /// Removes every cached copy of a track, whichever quality and format it was saved at.
    func removeDownload(_ trackURI: String) {
        for entry in entries where entry.trackURI == trackURI {
            try? FileManager.default.removeItem(at: entry.url)
        }
        refresh()
    }

    func remove(_ entry: OfflineCacheEntry) {
        try? FileManager.default.removeItem(at: entry.url)
        refresh()
    }

    /// Empties the cache. Only cache-written files are removed, as `AudioDiskCache.clear` promises.
    func clearAll() {
        cache.clear()
        refresh()
    }

    static func formattedSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
