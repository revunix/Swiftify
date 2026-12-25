//
//  AudioFetcherTests.swift
//  SwiftifyTests
//
//  The PlayPlay audio path over a stubbed transport: extended metadata, license, CDN and
//  decryption, using the engine's reference license response.
//

import Foundation
@testable import Swiftify
import Testing

struct AudioFetcherTests {
    private static let fileID = Data(repeating: 0xab, count: 16)
    private static let fileIDHex = fileID.map { String(format: "%02x", $0) }.joined()
    private static let response = PlayPlayTests.hex(PlayPlayTests.responseHex)
    private static let plaintext = [UInt8](Data("fLaC".utf8)) + (0 ..< 60).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 1) }

    /// A cache directory of the test's own, so the app's audio cache is never touched.
    private static func temporaryCacheDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "SwiftifyTests-AudioCache-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private static func audioFile(format: UInt32) -> Data {
        ProtobufWriter.message { writer in
            writer.bytes(field: 1, fileID)
            writer.varint(field: 2, format)
        }
    }

    private static func xmetaResponse(formats: [UInt32]) -> Data {
        let value = ProtobufWriter.message { writer in
            for format in formats {
                writer.message(field: 1) { entry in
                    entry.bytes(field: 1, audioFile(format: format))
                    entry.varint(field: 4, 4096)
                }
            }
        }
        let wrapped = ProtobufWriter.message { $0.bytes(field: 2, value) }
        let level3 = ProtobufWriter.message { $0.bytes(field: 3, wrapped) }
        let level2 = ProtobufWriter.message { $0.bytes(field: 3, level3) }
        return ProtobufWriter.message { $0.bytes(field: 2, level2) }
    }

    /// Encrypts the plaintext with the reference cipher, so the fetcher's own engine can
    /// decrypt it back.
    private static func ciphertext() throws -> Data {
        let engine = try PlayPlayEngine(directory: PlayPlayTests.dataDirectory)
        let key = try engine.derive(response)
        try engine.initCipher(key)
        var bytes = plaintext
        try engine.decrypt(offset: 0, data: &bytes)
        return Data(bytes)
    }

    @Test func `a lossless file is licensed, downloaded over the CDN and decrypted`() async throws {
        let encrypted = try Self.ciphertext()
        let credentials = spotifyCredentials { request in
            let url = try #require(request.url)
            let response: Data
            switch (request.httpMethod ?? "GET", url.path) {
            case ("POST", "/v1/clienttoken"):
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer at")
                #expect(request.value(forHTTPHeaderField: "App-Platform") == "Win32")
                #expect(request.value(forHTTPHeaderField: "Spotify-App-Version") == "1.3.14.3042")
                #expect(request.value(forHTTPHeaderField: "User-Agent") == "Spotify/1.3.14.3042")
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-protobuf")
                let fields = ProtobufReader.fields(in: try #require(request.httpBody))
                #expect(fields.last(1)?.value == 1)
                let clientData = ProtobufReader.fields(in: try #require(fields.last(2)?.bytes))
                #expect(clientData.last(1)?.string == "1.3.14.3042")
                #expect(clientData.last(2)?.string == "65b708073fc0480ea92a077233ca87bd")
                let connection = ProtobufReader.fields(in: try #require(clientData.last(3)?.bytes))
                #expect(connection.last(2)?.string == "test-device")
                let granted = ProtobufWriter.message { $0.string(field: 1, "playplay-ct") }
                response = ProtobufWriter.message { $0.bytes(field: 2, granted) }
            case ("POST", "/extended-metadata/v0/extended-metadata"):
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer at")
                #expect(request.value(forHTTPHeaderField: "Client-Token") == nil)
                let body = try #require(request.httpBody)
                #expect(body.contains(Data("spotify:track:test".utf8)))
                #expect(body.contains(ProtobufWriter.message { $0.varint(field: 1, 5) }))
                response = Self.xmetaResponse(formats: [16])
            case ("POST", "/playplay/v1/key/\(Self.fileIDHex)"):
                #expect(request.value(forHTTPHeaderField: "Client-Token") == "playplay-ct")
                #expect(request.value(forHTTPHeaderField: "App-Platform") == "Linux")
                #expect(request.value(forHTTPHeaderField: "Spotify-App-Version") == "130800620")
                #expect(request.value(forHTTPHeaderField: "User-Agent") == "Spotify/130800620 Linux/0 (PC desktop)")
                let fields = ProtobufReader.fields(in: try #require(request.httpBody))
                #expect(fields.last(1)?.value == 5)
                #expect(fields.last(2)?.bytes == Data(PlayPlayEngine.playPlayToken))
                #expect(fields.last(4)?.value == 1)
                #expect(fields.last(5)?.value == 1)
                #expect((fields.last(6)?.value ?? 0) > 1_700_000_000)
                response = Data(Self.response)
            case ("GET", "/storage-resolve/v2/files/audio/interactive/16/\(Self.fileIDHex)"):
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer at")
                response = Data(#"{"cdnurl":["https://spclient.test/audio"]}"#.utf8)
            case ("GET", "/audio"):
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                #expect(request.value(forHTTPHeaderField: "Range") == "bytes=0-")
                response = encrypted
            default:
                Issue.record("Unexpected request: \(request.httpMethod ?? "GET") \(url.path)")
                response = Data()
            }
            return (response, httpResponse(200, url: url))
        }

        let cacheDirectory = Self.temporaryCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }

        let fetcher = AudioFetcher(
            credentials: credentials,
            deviceId: "test-device",
            spclientHost: "spclient.test",
            cacheDirectory: cacheDirectory,
        )
        let audio = try await fetcher.fetch(trackURI: "spotify:track:test", name: "Test", quality: .lossless)

        #expect(audio.format == 16)
        #expect(audio.data == Data(Self.plaintext))
        #expect(audio.fileExtension == "flac")
    }

    @Test func `a cached track is served from disk before the network`() async throws {
        let cacheDirectory = Self.temporaryCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }

        let cache = AudioDiskCache(directory: cacheDirectory)
        let plaintext = Data(Self.plaintext)
        _ = cache.store(DecryptedAudio(format: 16, data: plaintext), trackURI: "spotify:track:test", quality: .lossless)

        let requests = Recorder<URLRequest>()
        let credentials = spotifyCredentials { request in
            requests.record(request)
            throw URLError(.notConnectedToInternet)
        }
        let fetcher = AudioFetcher(
            credentials: credentials,
            deviceId: "test-device",
            spclientHost: "spclient.test",
            cacheDirectory: cacheDirectory,
        )
        let audio = try await fetcher.fetch(trackURI: "spotify:track:test", name: "Test", quality: .lossless)

        #expect(audio.format == 16)
        #expect(audio.data == plaintext)
        #expect(requests.values.isEmpty)
    }

    @Test func `disk cache keys track quality and format, and keeps user-only permissions`() throws {
        let cacheDirectory = Self.temporaryCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }

        let cache = AudioDiskCache(directory: cacheDirectory, maximumBytes: 1024)
        let audio = DecryptedAudio(format: 2, data: Data(repeating: 0x5a, count: 16))
        let uri = "spotify:track:abc"

        let stored = try #require(cache.store(audio, trackURI: uri, quality: .high))
        #expect(stored.lastPathComponent == AudioDiskCache.fileName(trackURI: uri, quality: .high, format: 2))
        #expect(AudioDiskCache.fileName(trackURI: uri, quality: .high, format: 2)
            == "\(AudioDiskCache.fileStem(trackURI: uri, quality: .high))-2.audio")

        let loaded = try #require(cache.load(trackURI: uri, quality: .high))
        #expect(loaded.format == 2)
        #expect(loaded.data == audio.data)
        #expect(cache.load(trackURI: uri, quality: .veryHigh) == nil)
        #expect(cache.load(trackURI: "spotify:track:other", quality: .high) == nil)

        // DJ narration is never audio worth keeping.
        #expect(cache.store(audio, trackURI: "rustify:dj:segment", quality: .high) == nil)
        #expect(cache.load(trackURI: "rustify:dj:segment", quality: .high) == nil)

        let filePermissions = try #require(
            FileManager.default.attributesOfItem(atPath: stored.path)[.posixPermissions] as? NSNumber,
        )
        #expect(filePermissions.intValue == 0o600)
        let directoryPermissions = try #require(
            FileManager.default.attributesOfItem(atPath: cacheDirectory.path)[.posixPermissions] as? NSNumber,
        )
        #expect(directoryPermissions.intValue == 0o700)
    }

    @Test func `disk cache evicts the least recently used and leaves unrelated files`() throws {
        let cacheDirectory = Self.temporaryCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }

        // Two entries fit; a third pushes out the oldest, not the one just played.
        let cache = AudioDiskCache(directory: cacheDirectory, maximumBytes: 25)
        let audio = DecryptedAudio(format: 0, data: Data(repeating: 0x11, count: 10))
        let a = try #require(cache.store(audio, trackURI: "spotify:track:a", quality: .high))
        let b = try #require(cache.store(audio, trackURI: "spotify:track:b", quality: .high))

        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-300)], ofItemAtPath: a.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-200)], ofItemAtPath: b.path)

        let unrelated = cacheDirectory.appending(path: "notes.txt")
        try Data("keep".utf8).write(to: unrelated)
        let unrelatedAudio = cacheDirectory.appending(path: "notes.audio")
        try Data("keep".utf8).write(to: unrelatedAudio)

        // Playing a marks its access date as newest, so the untouched b goes next.
        #expect(cache.load(trackURI: "spotify:track:a", quality: .high) != nil)
        #expect(cache.store(audio, trackURI: "spotify:track:c", quality: .high) != nil)

        #expect(cache.load(trackURI: "spotify:track:a", quality: .high) != nil)
        #expect(cache.load(trackURI: "spotify:track:b", quality: .high) == nil)
        #expect(cache.load(trackURI: "spotify:track:c", quality: .high) != nil)
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedAudio.path))

        // Clearing removes only the entries the store wrote.
        cache.clear()
        #expect(cache.load(trackURI: "spotify:track:a", quality: .high) == nil)
        #expect(cache.load(trackURI: "spotify:track:c", quality: .high) == nil)
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedAudio.path))
    }

    @Test func `quality ranks prefer lossless and fall back in order`() {
        #expect(StreamQuality.lossless.rank(22) == 0)
        #expect(StreamQuality.lossless.rank(16) == 1)
        #expect(StreamQuality.lossless.rank(2) == 2)
        #expect(StreamQuality.lossless.rank(1) == 3)
        #expect(StreamQuality.lossless.rank(0) == 4)
        #expect(StreamQuality.lossless.rank(3) == nil)
        #expect(StreamQuality.veryHigh.rank(22) == nil)
        #expect(StreamQuality.low.rank(0) == 0)
        #expect(StreamQuality.automatic.rank(22) == 0)
    }
}
