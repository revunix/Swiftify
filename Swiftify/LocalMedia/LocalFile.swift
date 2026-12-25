//
//  LocalFile.swift
//  Swiftify
//
//  A local audio file the library holds, and how its tags and length are read.
//

import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// A chosen local audio file, persisted in the library's JSON store.
///
/// `bookmark` is a security-scoped bookmark, so the file opens across launches where the app
/// is sandboxed, and `path` is the fallback for a bookmark that resolves no longer.
nonisolated struct LocalFile: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let path: String
    var bookmark: Data?
    var title: String
    var artist: String
    var album: String
    var durationMs: Int64
    var artworkData: Data?

    /// The local URIs the player's state names a local track by. Not a Spotify URI, so nothing
    /// that parses Spotify ids or reports to Connect mistakes a local file for a streamable track.
    static let uriPrefix = "swiftify:local:"

    var uri: String {
        "\(Self.uriPrefix)\(id)"
    }

    var fileURL: URL {
        URL(fileURLWithPath: path)
    }

    static func isLocalURI(_ uri: String) -> Bool {
        uri.hasPrefix(uriPrefix)
    }

    static func id(from uri: String) -> String? {
        guard isLocalURI(uri) else { return nil }
        let id = String(uri.dropFirst(uriPrefix.count))
        return id.isEmpty ? nil : id
    }

    /// What AVAudioFile opens: MP3, AAC/M4A, FLAC, WAV, AIFF and CAF. Ogg is left out because
    /// Core Audio's file reader does not decode it.
    static let supportedExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "caf"]

    static var supportedContentTypes: [UTType] {
        let extensions = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "caf"]
        return extensions.compactMap { UTType(filenameExtension: $0) }
    }

    static func supports(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }
}

/// What is read from a file's tags and audio header.
nonisolated struct LocalFileMetadata: Sendable, Equatable {
    let title: String
    let artist: String
    let album: String
    let durationMs: Int64
    let artworkData: Data?
}

/// Reads the common tags, embedded artwork and length of a local audio file.
nonisolated enum LocalFileProbe {
    /// Probes `url` with AVAsset and opens it with AVAudioFile, so a file that cannot be decoded
    /// is refused here rather than when play is pressed.
    static func probe(url: URL) async throws -> LocalFileMetadata {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            throw LocalFileError.unreadable(url.lastPathComponent, reason: error.localizedDescription)
        }

        let asset = AVURLAsset(url: url)
        let metadata = try await asset.load(.commonMetadata)
        let assetDuration = try await asset.load(.duration)

        var title: String?
        var artist: String?
        var album: String?
        var artwork: Data?

        for item in metadata {
            guard let key = item.commonKey?.rawValue else { continue }
            switch key {
            case AVMetadataKey.commonKeyTitle.rawValue:
                title = cleaned(try? await item.load(.stringValue))
            case AVMetadataKey.commonKeyArtist.rawValue:
                artist = cleaned(try? await item.load(.stringValue))
            case AVMetadataKey.commonKeyAlbumName.rawValue:
                album = cleaned(try? await item.load(.stringValue))
            case AVMetadataKey.commonKeyArtwork.rawValue:
                artwork = try? await item.load(.dataValue)
            default:
                break
            }
        }

        let seconds = assetDuration.seconds
        let durationMs: Int64 = if seconds.isFinite, seconds > 0 {
            Int64((seconds * 1000).rounded())
        } else {
            Int64((Double(audioFile.length) / max(audioFile.processingFormat.sampleRate, 1) * 1000).rounded())
        }

        return LocalFileMetadata(
            title: title ?? url.deletingPathExtension().lastPathComponent,
            artist: artist ?? "",
            album: album ?? "",
            durationMs: max(durationMs, 0),
            artworkData: artwork,
        )
    }

    private static func cleaned(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// A local file as the audio pipeline plays it: enough to open the file and publish its state.
public nonisolated struct LocalAudioTrack: Sendable, Equatable {
    public let uri: String
    public let fileURL: URL
    public let durationMs: Int64

    public init(uri: String, fileURL: URL, durationMs: Int64) {
        self.uri = uri
        self.fileURL = fileURL
        self.durationMs = durationMs
    }
}

/// The security scoped URLs opened for one local playback session, released together when the
/// session ends.
@MainActor
final class LocalFileAccessScope {
    private var started: [URL] = []
    private var stopped = false

    func start(_ url: URL) {
        guard !stopped else { return }
        if url.startAccessingSecurityScopedResource() {
            started.append(url)
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        for url in started {
            url.stopAccessingSecurityScopedResource()
        }
        started.removeAll()
    }
}

/// Why a local file could not be added or played.
nonisolated enum LocalFileError: LocalizedError {
    case unsupportedFormat(String)
    case unreadable(String, reason: String)
    case storageFailed(String)

    var errorDescription: String? {
        switch self {
        case let .unsupportedFormat(name):
            String(localized: "local_files.error.unsupported \(name)")
        case let .unreadable(name, reason):
            String(localized: "local_files.error.unreadable \(name) \(reason)")
        case let .storageFailed(reason):
            String(localized: "local_files.error.storage \(reason)")
        }
    }
}
