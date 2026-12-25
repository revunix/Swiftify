//
//  LocalMediaTests.swift
//  SwiftifyTests
//
//  Local file probing/library persistence and the offline download cache's listing/removal,
//  all against temporary directories and a generated WAV. No network.
//

import Foundation
@testable import Swiftify
import Testing

@MainActor
struct LocalMediaTests {
    private static func temporaryDirectory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "SwiftifyTests-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    /// A deterministic 1-second, 44.1 kHz, mono, 16-bit PCM WAV.
    private static func writeTestWAV(to url: URL) throws {
        let sampleRate: UInt32 = 44_100
        let sampleCount: UInt32 = sampleRate
        let dataSize = sampleCount * 2

        var data = Data()
        func appendString(_ string: String) {
            data.append(contentsOf: Array(string.utf8))
        }
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }

        appendString("RIFF")
        append(UInt32(36 + dataSize))
        appendString("WAVE")
        appendString("fmt ")
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(sampleRate)
        append(sampleRate * 2)
        append(UInt16(2))
        append(UInt16(16))
        appendString("data")
        append(dataSize)
        for index in 0 ..< sampleCount {
            let value = Int16((sin(Double(index) / 20.0) * 8_000).rounded())
            append(value)
        }
        try data.write(to: url, options: .atomic)
    }

    @Test func `a generated WAV is probed for its length and filename title`() async throws {
        let directory = Self.temporaryDirectory("WAV")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "Test Tone.wav")
        try Self.writeTestWAV(to: url)

        let metadata = try await LocalFileProbe.probe(url: url)
        #expect(metadata.title == "Test Tone")
        #expect(metadata.artist.isEmpty)
        #expect(metadata.album.isEmpty)
        #expect((900 ... 1_100).contains(metadata.durationMs))
        #expect(LocalFile.supports(url))
    }

    @Test func `adding a file persists it with a local URI and reloads it`() async throws {
        let directory = Self.temporaryDirectory("Library")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let audioURL = directory.appending(path: "Persisted.wav")
        try Self.writeTestWAV(to: audioURL)
        let storeURL = directory.appending(path: "LocalFiles.json")

        let library = LocalFileLibrary(storageURL: storeURL)
        let added = try await library.add(urls: [audioURL])
        #expect(added.count == 1)
        #expect(library.files.count == 1)
        let file = try #require(library.files.first)
        #expect(file.title == "Persisted")
        #expect(file.path == audioURL.standardizedFileURL.path)
        #expect(LocalFile.isLocalURI(file.uri))
        #expect(LocalFile.id(from: file.uri) == file.id)
        #expect(library.file(uri: file.uri)?.id == file.id)
        #expect((900 ... 1_100).contains(file.durationMs))

        // Adding the same path again does not duplicate it.
        let again = try await library.add(urls: [audioURL])
        #expect(again.isEmpty)

        // A fresh library reads the saved record back.
        let reloaded = LocalFileLibrary(storageURL: storeURL)
        #expect(reloaded.files.count == 1)
        #expect(reloaded.files.first?.id == file.id)
        #expect(reloaded.files.first?.title == "Persisted")

        // Resolving for playback keeps one track per file, mapped back by its library id.
        let resolved = library.playbackTracks(for: library.files)
        #expect(resolved.tracks.count == 1)
        #expect(resolved.indices[file.id] == 0)
        #expect(resolved.tracks.first?.uri == file.uri)
        resolved.scope.stop()

        library.remove(file)
        #expect(library.files.isEmpty)
        #expect(LocalFileLibrary(storageURL: storeURL).files.isEmpty)
    }

    @Test func `an unsupported extension is refused`() async throws {
        let directory = Self.temporaryDirectory("Unsupported")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "notes.ogg")
        try Data("not audio".utf8).write(to: url)
        let library = LocalFileLibrary(storageURL: directory.appending(path: "LocalFiles.json"))
        await #expect(throws: LocalFileError.self) {
            try await library.add(urls: [url])
        }
    }

    @Test func `offline cache entries list their track, size and quality, and remove cleanly`() async throws {
        let directory = Self.temporaryDirectory("Offline")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let cache = AudioDiskCache(directory: directory, maximumBytes: 10_000_000)
        let firstURI = "spotify:track:localMediaTestOne"
        let secondURI = "spotify:track:localMediaTestTwo"
        let firstAudio = DecryptedAudio(format: 2, data: Data("OggS".utf8) + Data(repeating: 7, count: 1_024))
        let secondAudio = DecryptedAudio(format: 16, data: Data("fLaC".utf8) + Data(repeating: 3, count: 2_048))

        let firstURL = try #require(cache.store(firstAudio, trackURI: firstURI, quality: .high))
        let secondURL = try #require(cache.store(secondAudio, trackURI: secondURI, quality: .lossless))
        // A stray file in the directory is not a cache entry and must be left alone.
        let strayURL = directory.appending(path: "notes.txt")
        try Data("keep".utf8).write(to: strayURL)

        let downloads = OfflineDownloads(cache: cache)
        #expect(downloads.entries.count == 2)
        #expect(downloads.totalBytes == Int64(firstAudio.data.count + secondAudio.data.count))
        #expect(downloads.isDownloaded(firstURI))
        #expect(downloads.isDownloaded(secondURI))

        let first = try #require(downloads.entries.first { $0.trackURI == firstURI })
        #expect(first.quality == .high)
        #expect(first.format == 2)
        #expect(first.fileSize == Int64(firstAudio.data.count))
        #expect(first.url.resolvingSymlinksInPath() == firstURL.resolvingSymlinksInPath())
        #expect(first.formatLabel == "Ogg 320")

        let second = try #require(downloads.entries.first { $0.trackURI == secondURI })
        #expect(second.quality == .lossless)
        #expect(second.formatLabel == "FLAC")

        downloads.removeDownload(firstURI)
        #expect(downloads.entries.map(\.trackURI) == [secondURI])
        #expect(downloads.totalBytes == Int64(secondAudio.data.count))
        #expect(!FileManager.default.fileExists(atPath: firstURL.path))
        #expect(FileManager.default.fileExists(atPath: secondURL.path))

        downloads.clearAll()
        #expect(downloads.entries.isEmpty)
        #expect(downloads.totalBytes == 0)
        #expect(!FileManager.default.fileExists(atPath: secondURL.path))
        #expect(FileManager.default.fileExists(atPath: strayURL.path))
    }
}
