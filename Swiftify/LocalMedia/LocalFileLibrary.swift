//
//  LocalFileLibrary.swift
//  Swiftify
//
//  The user's chosen local audio files: adding them, persisting them with security-scoped
//  bookmarks, and resolving them again for playback.
//

import Foundation
import Observation

@MainActor
@Observable
final class LocalFileLibrary {
    static let shared = LocalFileLibrary()

    private(set) var files: [LocalFile] = []

    private let storageURL: URL

    /// The store is `Application Support/Swiftify/LocalFiles.json`, beside the audio cache.
    nonisolated static var defaultStorageURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appending(path: "Swiftify", directoryHint: .isDirectory)
            .appending(path: "LocalFiles.json", directoryHint: .notDirectory)
    }

    init(storageURL: URL = LocalFileLibrary.defaultStorageURL) {
        self.storageURL = storageURL
        load()
    }

    /// Adds the chosen files, reading their tags and length once and storing the result. A file
    /// already in the library is skipped rather than added twice.
    @discardableResult
    func add(urls: [URL]) async throws -> [LocalFile] {
        var added: [LocalFile] = []
        for url in urls {
            let fileURL = url.standardizedFileURL
            guard LocalFile.supports(fileURL) else {
                throw LocalFileError.unsupportedFormat(fileURL.lastPathComponent)
            }
            if files.contains(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == fileURL.path }) {
                continue
            }

            let accessing = fileURL.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    fileURL.stopAccessingSecurityScopedResource()
                }
            }

            let metadata = try await LocalFileProbe.probe(url: fileURL)
            let bookmark = (try? fileURL.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil,
            )) ?? (try? fileURL.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil,
            ))

            let file = LocalFile(
                id: UUID().uuidString,
                path: fileURL.path,
                bookmark: bookmark,
                title: metadata.title,
                artist: metadata.artist,
                album: metadata.album,
                durationMs: metadata.durationMs,
                artworkData: metadata.artworkData,
            )
            files.append(file)
            added.append(file)
        }
        if !added.isEmpty {
            save()
        }
        return added
    }

    func remove(_ file: LocalFile) {
        files.removeAll { $0.id == file.id }
        save()
    }

    func remove(id: String) {
        files.removeAll { $0.id == id }
        save()
    }

    func file(uri: String) -> LocalFile? {
        guard let id = LocalFile.id(from: uri) else { return nil }
        return files.first { $0.id == id }
    }

    func contains(path: String) -> Bool {
        files.contains { $0.path == path }
    }

    /// Resolves a persisted file's path, preferring its security-scoped bookmark.
    func resolveURL(for file: LocalFile) -> URL {
        if let bookmark = file.bookmark {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale,
            ) {
                return url
            }
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale,
            ) {
                return url
            }
        }
        return file.fileURL
    }

    /// Opens security scope for the files a playback session will play, resolving each to a URL
    /// the pipeline can read. Files that resolve to nothing are left out; the returned indices map
    /// a library id to its place among the playable tracks.
    func playbackTracks(for files: [LocalFile]) -> (tracks: [LocalAudioTrack], indices: [String: Int], scope: LocalFileAccessScope) {
        let scope = LocalFileAccessScope()
        var tracks: [LocalAudioTrack] = []
        var indices: [String: Int] = [:]
        for file in files {
            let url = resolveURL(for: file)
            guard FileManager.default.isReadableFile(atPath: url.path) else { continue }
            scope.start(url)
            let index = tracks.count
            tracks.append(LocalAudioTrack(uri: file.uri, fileURL: url, durationMs: file.durationMs))
            indices[file.id] = index
        }
        return (tracks, indices, scope)
    }

    // MARK: - Storage

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([LocalFile].self, from: data)
        else { return }
        files = decoded
    }

    private func save() {
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(files)
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            debugLog("LocalFileLibrary", "Saving local files failed: \(error.localizedDescription)")
        }
    }
}
