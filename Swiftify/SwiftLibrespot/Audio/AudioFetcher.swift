//
//  AudioFetcher.swift
//  SwiftLibrespot
//
//  Downloads a track's audio through spclient and decrypts it with PlayPlay.
//
//  The path matches Spotify's own desktop client: extended-metadata names the
//  audio files, the PlayPlay license endpoint grants a key for a file, and the
//  CDN's ciphertext is decrypted locally. No accesspoint audio keys are asked
//  for, so accounts Spotify refuses those still play.
//

import Foundation

/// Streaming quality for the native player, ranked on Spotify's audio format numbers:
/// 22 = FLAC 24-bit, 16 = FLAC, 2 = Ogg 320, 1 = Ogg 160, 0 = Ogg 96.
nonisolated enum StreamQuality: Sendable, Equatable {
    case automatic
    case low
    case normal
    case high
    case veryHigh
    case lossless

    /// Lower ranks are preferred. Every tier falls back to a supported format below it.
    func rank(_ format: UInt32) -> Int? {
        switch self {
        case .automatic, .lossless:
            switch format {
            case 22: 0
            case 16: 1
            case 2: 2
            case 1: 3
            case 0: 4
            default: nil
            }
        case .veryHigh:
            switch format {
            case 2: 0
            case 1: 1
            case 0: 2
            default: nil
            }
        case .high:
            switch format {
            case 1: 0
            case 0: 1
            case 2: 2
            default: nil
            }
        case .normal, .low:
            switch format {
            case 0: 0
            case 1: 1
            case 2: 2
            default: nil
            }
        }
    }

    /// Stable name for the disk cache's key, one per quality tier.
    var cacheToken: String {
        switch self {
        case .automatic: "automatic"
        case .low: "low"
        case .normal: "normal"
        case .high: "high"
        case .veryHigh: "veryHigh"
        case .lossless: "lossless"
        }
    }

    static let cacheTokens: Set<String> = ["automatic", "low", "normal", "high", "veryHigh", "lossless"]
}

/// A decrypted track file, ready for an audio decoder.
nonisolated struct DecryptedAudio: Sendable {
    /// Spotify's format number: 22 FLAC 24-bit, 16 FLAC, 2 Ogg 320, 1 Ogg 160, 0 Ogg 96.
    let format: UInt32
    let data: Data

    /// The container magic names the decoder, independent of the format number.
    var fileExtension: String {
        if data.starts(with: Data("fLaC".utf8)) { return "flac" }
        if data.starts(with: Data("ID3".utf8)) { return "mp3" }
        if let first = data.first, first == 0xFF, data.count > 1, data[data.startIndex + 1] & 0xE0 == 0xE0 {
            return "mp3"
        }
        return "ogg"
    }
}

/// Decrypted audio kept on disk under Application Support/Swiftify/AudioCache.
///
/// A file is one track at one quality and format, named from those three, so a cache hit
/// still needs no network: a lookup for track and quality finds the format in the file name.
/// Writes are atomic and user-only (0600, in a 0700 directory); the directory is bounded to
/// 1 GB by default, evicting the least recently used files first. Only files this store
/// wrote are ever removed.
nonisolated struct AudioDiskCache: Sendable {
    static let defaultMaximumBytes: Int64 = 1_073_741_824
    static let fileExtension = "audio"

    /// `~/Library/Application Support/Swiftify/AudioCache`.
    nonisolated static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appending(path: "Swiftify", directoryHint: .isDirectory)
            .appending(path: "AudioCache", directoryHint: .isDirectory)
    }

    let directory: URL
    let maximumBytes: Int64

    init(directory: URL = AudioDiskCache.defaultDirectory, maximumBytes: Int64 = AudioDiskCache.defaultMaximumBytes) {
        self.directory = directory
        self.maximumBytes = maximumBytes
    }

    /// Whether a URI is audio worth caching: DJ narration clips are not tracks.
    static func isCacheable(_ trackURI: String) -> Bool {
        !trackURI.isEmpty && !trackURI.hasPrefix("rustify:dj:")
    }

    /// The key's stem before the format: the URI hex-encoded, then the quality.
    static func fileStem(trackURI: String, quality: StreamQuality) -> String {
        let encoded = trackURI.utf8.map { String(format: "%02x", $0) }.joined()
        return "\(encoded)-\(quality.cacheToken)"
    }

    /// The cache key: track + quality + format, as a safe file name.
    static func fileName(trackURI: String, quality: StreamQuality, format: UInt32) -> String {
        "\(fileStem(trackURI: trackURI, quality: quality))-\(format).\(fileExtension)"
    }

    /// The decrypted audio for a track at a quality, if this store has one. Reading marks the
    /// file as recently used, which is what keeps eviction away from what is being played.
    func load(trackURI: String, quality: StreamQuality) -> DecryptedAudio? {
        guard Self.isCacheable(trackURI) else { return nil }
        let fileManager = FileManager.default
        let prefix = Self.fileStem(trackURI: trackURI, quality: quality) + "-"
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles],
        ) else { return nil }

        let candidates = urls.compactMap { url -> (url: URL, format: UInt32, accessed: Date)? in
            let name = url.lastPathComponent
            guard name.hasPrefix(prefix), name.hasSuffix(".\(Self.fileExtension)") else { return nil }
            let formatPart = name.dropFirst(prefix.count).dropLast(Self.fileExtension.count + 1)
            guard let format = UInt32(formatPart) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (url, format, date)
        }
        guard let chosen = candidates.max(by: { $0.accessed < $1.accessed }) else { return nil }
        guard let data = try? Data(contentsOf: chosen.url), !data.isEmpty else {
            // A truncated or unreadable entry is safe to drop: the next fetch refills it.
            try? fileManager.removeItem(at: chosen.url)
            return nil
        }
        touch(chosen.url)
        return DecryptedAudio(format: chosen.format, data: data)
    }

    /// Writes decrypted audio atomically under its key, then trims the directory to its bound.
    /// Narrows permissions to user-only and ignores any file this store did not write.
    @discardableResult
    func store(_ audio: DecryptedAudio, trackURI: String, quality: StreamQuality) -> URL? {
        guard Self.isCacheable(trackURI) else { return nil }
        let fileManager = FileManager.default
        let url = directory.appending(path: Self.fileName(trackURI: trackURI, quality: quality, format: audio.format))
        let temporary = directory.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

            try audio.data.write(to: temporary, options: .atomic)
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            if fileManager.fileExists(atPath: url.path) {
                _ = try fileManager.replaceItemAt(url, withItemAt: temporary)
            } else {
                try fileManager.moveItem(at: temporary, to: url)
            }
            try? fileManager.setAttributes([.posixPermissions: 0o600, .modificationDate: Date()], ofItemAtPath: url.path)
            evictIfNeeded()
            return url
        } catch {
            try? fileManager.removeItem(at: temporary)
            debugLog("AudioDiskCache", "Store failed for \(trackURI): \(error)")
            return nil
        }
    }

    /// Removes every file this store wrote, leaving anything else in the directory alone.
    func clear() {
        let fileManager = FileManager.default
        guard let urls = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in urls where Self.isCacheFile(url) {
            try? fileManager.removeItem(at: url)
        }
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    /// Evicts least recently used files until the directory fits. Access updates the
    /// modification date, so the oldest date is the file least recently played.
    private func evictIfNeeded() {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return
        }

        var entries: [(url: URL, size: Int64, accessed: Date)] = []
        var total: Int64 = 0
        for url in urls where Self.isCacheFile(url) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let size = Int64(values?.fileSize ?? 0)
            let accessed = values?.contentModificationDate ?? .distantPast
            entries.append((url, size, accessed))
            total += size
        }

        for entry in entries.sorted(by: { $0.accessed < $1.accessed }) {
            guard total > maximumBytes else { break }
            do {
                try fileManager.removeItem(at: entry.url)
                total -= entry.size
            } catch {
                debugLog("AudioDiskCache", "Evicting \(entry.url.lastPathComponent) failed: \(error)")
            }
        }
    }

    /// A file this store wrote: hex track URI, known quality and numeric format, ending in `.audio`.
    static func isCacheFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        let suffix = ".\(fileExtension)"
        guard name.hasSuffix(suffix) else { return false }
        let parts = name.dropLast(suffix.count).split(separator: "-")
        guard parts.count == 3,
              !parts[0].isEmpty,
              parts[0].allSatisfy(\.isHexDigit),
              StreamQuality.cacheTokens.contains(String(parts[1])),
              UInt32(parts[2]) != nil
        else { return false }
        return true
    }
}

/// Fetches and decrypts audio for track URIs.
actor AudioFetcher {
    private struct AudioFileEntry {
        let fileIdHex: String
        let format: UInt32
        let sizeHint: UInt64
    }

    private let credentials: SpotifyCredentials
    private let spclientHost: String
    private let deviceId: String
    private let diskCache: AudioDiskCache

    /// Formats the account was refused, tried last for an hour. The format of one track says
    /// nothing about the next, so only refusals are kept.
    private var refusedFormats: [UInt32: Date] = [:]

    /// The application token issued to the desktop client shape for the PlayPlay license
    /// endpoint. Kept until that endpoint refuses it, as rustify does.
    private var playPlayClientToken: String?

    /// Decrypted audio for the last few tracks, so a prefetch that started just before the
    /// track changed is not fetched and decrypted a second time.
    private struct CachedAudio {
        let format: UInt32
        let data: Data
    }
    private var cache: [String: CachedAudio] = [:]
    private var cacheOrder: [String] = []

    init(
        credentials: SpotifyCredentials,
        deviceId: String,
        spclientHost: String? = nil,
        cacheDirectory: URL? = nil,
        maximumCacheBytes: Int64 = AudioDiskCache.defaultMaximumBytes,
    ) {
        self.credentials = credentials
        self.deviceId = deviceId
        self.spclientHost = spclientHost ?? "spclient.wg.spotify.com"
        self.diskCache = AudioDiskCache(
            directory: cacheDirectory ?? AudioDiskCache.defaultDirectory,
            maximumBytes: maximumCacheBytes,
        )
    }

    /// Removes the decrypted-audio cache, for a logout that should leave nothing playable behind.
    nonisolated static func clearDiskCache() {
        AudioDiskCache().clear()
    }

    // MARK: - Public

    /// Resolves, licenses, downloads and decrypts `trackURI`.
    ///
    /// Withdrawn releases that refuse every format fall back to Spotify's alternative track
    /// versions from extended metadata, as rustify does.
    func fetch(trackURI: String, name: String, quality: StreamQuality) async throws -> DecryptedAudio {
        let cacheKey = "\(trackURI)#\(quality)"
        if let cached = cache[cacheKey] {
            debugLog("AudioFetcher", "\(trackURI): decrypted cache hit")
            return DecryptedAudio(format: cached.format, data: cached.data)
        }
        if let cached = diskCache.load(trackURI: trackURI, quality: quality) {
            debugLog("AudioFetcher", "\(trackURI): disk cache hit")
            remember(cached, cacheKey: cacheKey)
            return cached
        }
        PlayPlayEngine.preload()
        do {
            let audio = try await fetchRelease(trackURI: trackURI, quality: quality)
            remember(audio, cacheKey: cacheKey)
            diskCache.store(audio, trackURI: trackURI, quality: quality)
            return audio
        } catch let error as FetchError where error.unavailable {
            throw LibrespotError.trackUnavailable(name: name)
        } catch let error as FetchError where error.status == 403 {
            let alternatives = (try? await alternativeTracks(for: trackURI)) ?? []
            for uri in alternatives {
                do {
                    let audio = try await fetchRelease(trackURI: uri, quality: quality)
                    remember(audio, cacheKey: cacheKey)
                    diskCache.store(audio, trackURI: trackURI, quality: quality)
                    return audio
                } catch let error as FetchError where error.status == 429 {
                    throw error.asLibrespotError()
                } catch {
                    continue
                }
            }
            throw error.asLibrespotError()
        } catch let error as FetchError {
            throw error.asLibrespotError()
        }
    }

    /// The last few decrypted tracks in memory, matching the disk cache's key.
    private func remember(_ audio: DecryptedAudio, cacheKey: String) {
        cache[cacheKey] = CachedAudio(format: audio.format, data: audio.data)
        cacheOrder.removeAll { $0 == cacheKey }
        cacheOrder.append(cacheKey)
        while cacheOrder.count > 3 {
            let evicted = cacheOrder.removeFirst()
            cache[evicted] = nil
        }
    }

    // MARK: - Release

    private func fetchRelease(trackURI: String, quality: StreamQuality) async throws -> DecryptedAudio {
        let fetchStart = ContinuousClock.now
        let files = try await audioFiles(for: trackURI)
        debugLog("AudioFetcher", "\(trackURI): \(files.count) file(s) in \(fetchStart.duration(to: .now))")
        let candidates = order(files, quality: quality)
        guard !candidates.isEmpty else {
            throw LibrespotError.invalidState("No supported audio format for the selected streaming quality")
        }

        let now = Date()
        refusedFormats = refusedFormats.filter { now.timeIntervalSince($0.value) < 3600 }

        var lastError: FetchError?
        for candidate in candidates {
            do {
                debugLog("AudioFetcher", "\(trackURI): licensing format \(candidate.format)")
                let license = try await license(fileIdHex: candidate.fileIdHex)
                debugLog("AudioFetcher", "\(trackURI): license granted, downloading \(candidate.fileIdHex.prefix(8))…")
                let encrypted = try await download(candidate)
                debugLog("AudioFetcher", "\(trackURI): downloaded \(encrypted.count) bytes, decrypting")
                let decrypted = try decrypt(encrypted, license: license)
                debugLog("AudioFetcher", "\(trackURI): decrypted \(decrypted.count) bytes in \(fetchStart.duration(to: .now))")
                refusedFormats[candidate.format] = nil
                return DecryptedAudio(format: candidate.format, data: decrypted)
            } catch let error as FetchError {
                debugLog("AudioFetcher", "\(trackURI): format \(candidate.format) failed HTTP \(error.status): \(error.message)")
                if error.status == 403 {
                    refusedFormats[candidate.format] = Date()
                    lastError = error
                    continue
                }
                throw error
            }
        }
        throw lastError ?? FetchError(status: 403, message: "PlayPlay refused every audio format")
    }

    private func order(_ files: [AudioFileEntry], quality: StreamQuality) -> [AudioFileEntry] {
        files
            .filter { quality.rank($0.format) != nil }
            .sorted { left, right in
                let lRefused = refusedFormats[left.format] != nil
                let rRefused = refusedFormats[right.format] != nil
                if lRefused != rRefused { return !lRefused }
                return (quality.rank(left.format) ?? .max) < (quality.rank(right.format) ?? .max)
            }
    }

    // MARK: - Extended metadata

    private func audioFiles(for trackURI: String) async throws -> [AudioFileEntry] {
        let raw = try await extendedMetadata(uris: [trackURI], kind: 5)
        let value = try extensionValue(raw)
        var files: [AudioFileEntry] = []
        for field in ProtobufReader.fields(in: value) where field.number == 1 && field.wireType == 2 {
            let entryFields = ProtobufReader.fields(in: field.bytes)
            guard let audioFileData = entryFields.last(1)?.bytes else { continue }
            let audioFields = ProtobufReader.fields(in: audioFileData)
            guard let id = audioFields.last(1)?.bytes, !id.isEmpty else { continue }
            let format = UInt32(truncatingIfNeeded: audioFields.last(2)?.value ?? 0)
            let size = entryFields.last(4)?.value ?? 0
            files.append(AudioFileEntry(
                fileIdHex: id.map { String(format: "%02x", $0) }.joined(),
                format: format,
                sizeHint: size,
            ))
        }
        if files.isEmpty {
            throw FetchError(status: 200, message: "xmeta: no audio files found", unavailable: true)
        }
        return files
    }

    private func alternativeTracks(for trackURI: String) async throws -> [String] {
        let raw = try await extendedMetadata(uris: [trackURI], kind: 10)
        let value = try extensionValue(raw)
        var uris: [String] = []
        for field in ProtobufReader.fields(in: value) where field.number == 13 && field.wireType == 2 {
            guard let gid = ProtobufReader.fields(in: field.bytes).last(1)?.bytes,
                  let uri = Self.trackURI(fromGID: gid)
            else { continue }
            uris.append(uri)
        }
        return uris
    }

    /// One request to spclient's extended-metadata endpoint, as rustify builds it.
    private func extendedMetadata(uris: [String], kind: UInt64) async throws -> Data {
        let body = ProtobufWriter.message { outer in
            for uri in uris {
                outer.message(field: 2) { entry in
                    entry.string(field: 1, uri)
                    entry.message(field: 2) { query in
                        query.varint(field: 1, kind)
                    }
                }
            }
        }
        let url = URL(string: "https://\(spclientHost)/extended-metadata/v0/extended-metadata")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue("application/protobuf", forHTTPHeaderField: "Accept")
        request.httpBody = body

        var headers = Self.desktopHeaders
        headers["App-Platform"] = "Win32"
        let sent = try await send(request, headers: headers)
        guard sent.status == 200 else {
            throw FetchError(status: sent.status, message: "Extended metadata failed")
        }
        return sent.data
    }

    /// `raw[2][3][3][2]`, the path to the extension value in a batched metadata response.
    private func extensionValue(_ raw: Data) throws -> Data {
        var value = raw
        for fieldNumber in [2, 3, 3, 2] {
            guard let next = ProtobufReader.fields(in: value).last(fieldNumber)?.bytes else {
                throw FetchError(status: 200, message: "xmeta: malformed extension response")
            }
            value = next
        }
        return value
    }

    private static func strippingOggContainerPrefix(_ data: Data) -> Data {
        var offset = 0
        while offset + 27 <= data.count,
              data[data.startIndex + offset ..< data.startIndex + offset + 4] == Data("OggS".utf8)
        {
            let flags = data[data.startIndex + offset + 5]
            let segments = Int(data[data.startIndex + offset + 26])
            guard offset + 27 + segments <= data.count else { break }
            var body = 0
            for index in 0 ..< segments {
                body += Int(data[data.startIndex + offset + 27 + index])
            }
            let pageLength = 27 + segments + body
            if flags == 0x02 {
                return data.subdata(in: (data.startIndex + offset) ..< data.endIndex)
            }
            guard pageLength > 0 else { break }
            offset += pageLength
        }
        return data
    }

    private static func trackURI(fromGID gid: Data) -> String? {
        guard gid.count == 16 else { return nil }
        let digits = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8)
        var value = gid.reduce(UInt128(0)) { ($0 << 8) | UInt128($1) }
        var id = [UInt8](repeating: 0, count: 22)
        for index in stride(from: 21, through: 0, by: -1) {
            id[index] = digits[Int(value % 62)]
            value /= 62
        }
        return "spotify:track:\(String(decoding: id, as: UTF8.self))"
    }

    // MARK: - PlayPlay license

    private func license(fileIdHex: String) async throws -> [UInt8] {
        let now = UInt64(Date().timeIntervalSince1970)
        let body = ProtobufWriter.message { writer in
            writer.varint(field: 1, PlayPlayEngine.playPlayVersion)
            writer.bytes(field: 2, Data(PlayPlayEngine.playPlayToken))
            writer.varint(field: 4, 1) // INTERACTIVE (accepted for free accounts)
            writer.varint(field: 5, 1) // AUDIO_TRACK
            writer.varint(field: 6, now)
        }
        let url = URL(string: "https://\(spclientHost)/playplay/v1/key/\(fileIdHex)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body

        var headers = Self.desktopHeaders
        headers["App-Platform"] = "Linux"
        headers["Spotify-App-Version"] = "130800620"
        headers["User-Agent"] = "Spotify/130800620 Linux/0 (PC desktop)"
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        headers["Origin"] = "https://spclient.wg.spotify.com"

        for attempt in 0 ..< 2 {
            let token = try await playPlayClientToken(forceRefresh: attempt > 0)
            headers["Client-Token"] = token
            let sent = try await send(request, headers: headers)
            if sent.status == 401 {
                playPlayClientToken = nil
                if attempt == 0 { continue }
            }
            guard sent.status == 200 else {
                throw FetchError(status: sent.status, message: "PlayPlay license failed")
            }
            guard sent.data.count == 24 else {
                throw FetchError(status: 200, message: "playplay: expected 24 bytes, got \(sent.data.count)")
            }
            return [UInt8](sent.data)
        }
        throw FetchError(status: 401, message: "PlayPlay license refused every token")
    }

    /// The Client-Token the PlayPlay license endpoint expects: issued by clienttoken.spotify.com
    /// to the desktop application shape rustify uses (`client_version 1.3.14.3042`, Windows
    /// connectivity data, authenticated as the signed-in account), not the app's general token.
    private func playPlayClientToken(forceRefresh: Bool) async throws -> String {
        if !forceRefresh, let playPlayClientToken {
            return playPlayClientToken
        }
        let body = Self.playPlayClientTokenRequest(deviceId: deviceId)
        var request = URLRequest(url: URL(string: "https://clienttoken.spotify.com/v1/clienttoken")!)
        request.httpMethod = "POST"
        request.httpBody = body
        var headers = Self.desktopHeaders
        headers["Content-Type"] = "application/x-protobuf"
        headers["Accept"] = "application/x-protobuf"
        let sent = try await send(request, headers: headers)
        guard sent.status == 200 else {
            throw FetchError(status: sent.status, message: "clienttoken request failed")
        }
        guard let granted = ProtobufReader.fields(in: sent.data).last(2)?.bytes,
              let tokenBytes = ProtobufReader.fields(in: granted).last(1)?.bytes,
              let token = String(data: tokenBytes, encoding: .utf8),
              !token.isEmpty
        else {
            throw FetchError(status: 200, message: "clienttoken response has no token")
        }
        playPlayClientToken = token
        return token
    }

    nonisolated static func playPlayClientTokenRequest(deviceId: String) -> Data {
        let win = ProtobufWriter.message { writer in
            writer.varint(field: 1, 10)
            writer.varint(field: 3, 22631)
            writer.varint(field: 4, 2)
            writer.varint(field: 6, 9)
            writer.varint(field: 7, 34404)
            writer.varint(field: 8, 34404)
            writer.varint(field: 10, 1)
        }
        let inner = ProtobufWriter.message { $0.bytes(field: 4, win) }
        let connection = ProtobufWriter.message { writer in
            writer.bytes(field: 1, inner)
            writer.string(field: 2, deviceId)
        }
        let clientData = ProtobufWriter.message { writer in
            writer.string(field: 1, "1.3.14.3042")
            writer.string(field: 2, "65b708073fc0480ea92a077233ca87bd")
            writer.bytes(field: 3, connection)
        }
        return ProtobufWriter.message { writer in
            writer.varint(field: 1, 1)
            writer.bytes(field: 2, clientData)
        }
    }

    private func decrypt(_ encrypted: Data, license: [UInt8]) throws -> Data {
        do {
            let engine = try PlayPlayEngine()
            let key = try engine.derive(license)
            try engine.initCipher(key)
            var bytes = [UInt8](encrypted)
            try engine.decrypt(offset: 0, data: &bytes)
            guard bytes.starts(with: Data("OggS".utf8)) || bytes.starts(with: Data("fLaC".utf8)) else {
                throw LibrespotError.decryptionFailed("Decrypted data is not audio")
            }
            let data = Data(bytes)
            // Spotify prepends its own container page (flags 0x06) ahead of a clean Ogg
            // Vorbis BOS page (flags 0x02), which Core Audio's Ogg decoder rejects.
            return data.starts(with: Data("OggS".utf8)) ? Self.strippingOggContainerPrefix(data) : data
        } catch let error as LibrespotError {
            throw error
        } catch {
            throw LibrespotError.decryptionFailed(error.localizedDescription)
        }
    }

    // MARK: - CDN download

    private func download(_ file: AudioFileEntry) async throws -> Data {
        let path = "https://\(spclientHost)/storage-resolve/v2/files/audio/interactive/\(file.format)/\(file.fileIdHex)?version=10000000&product=9&platform=39&alt=json"
        guard let url = URL(string: path) else {
            throw FetchError(status: 200, message: "storage-resolve path is invalid")
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let resolved = try await send(request, headers: Self.desktopHeaders)
        guard resolved.status == 200 else {
            throw FetchError(status: resolved.status, message: "storage-resolve failed")
        }
        guard let json = try? JSONSerialization.jsonObject(with: resolved.data) as? [String: Any],
              let urls = json["cdnurl"] as? [String],
              !urls.isEmpty
        else {
            throw FetchError(status: 200, message: "storage-resolve response has no cdnurl array")
        }

        var lastError: Error?
        for urlString in urls {
            guard let cdnURL = URL(string: urlString) else { continue }
            for attempt in 0 ..< 2 {
                var cdnRequest = URLRequest(url: cdnURL)
                cdnRequest.setValue("bytes=0-", forHTTPHeaderField: "Range")
                cdnRequest.setValue(Self.desktopHeaders["User-Agent"], forHTTPHeaderField: "User-Agent")
                do {
                    let (data, response) = try await credentials.transport(cdnRequest)
                    guard let http = response as? HTTPURLResponse,
                          http.statusCode == 200 || http.statusCode == 206,
                          !data.isEmpty
                    else {
                        throw FetchError(status: (response as? HTTPURLResponse)?.statusCode ?? 404, message: "CDN download failed")
                    }
                    return data
                } catch {
                    lastError = error
                    if attempt == 0 {
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                }
            }
        }
        throw lastError ?? FetchError(status: 404, message: "no CDN URL worked")
    }

    // MARK: - Transport

    private static let desktopHeaders: [String: String] = [
        "User-Agent": "Spotify/1.3.14.3042",
        "App-Platform": "Win32",
        "Spotify-App-Version": "1.3.14.3042",
    ]

    private func send(
        _ request: URLRequest,
        headers: [String: String],
    ) async throws -> (data: Data, status: Int) {
        var last: (data: Data, status: Int)?
        for attempt in 0 ..< 2 {
            var request = request
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            do {
                let access = try await credentials.accessToken()
                request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
                let (data, response) = try await credentials.transport(request)
                guard let http = response as? HTTPURLResponse else {
                    throw FetchError(status: 0, message: "Non-HTTP response")
                }
                if http.statusCode == 401 {
                    last = (data, http.statusCode)
                    if attempt == 0 {
                        try? await credentials.refreshAccessToken?()
                        continue
                    }
                }
                return (data, http.statusCode)
            } catch let error as FetchError {
                throw error
            } catch {
                throw FetchError(status: 0, message: error.localizedDescription)
            }
        }
        return last ?? (Data(), 401)
    }
}

/// A fetch failure with the HTTP status the fallback rules key on.
private nonisolated struct FetchError: Error {
    let status: Int
    let message: String
    var unavailable = false

    func asLibrespotError() -> LibrespotError {
        switch status {
        case 429:
            return .requestFailed("PlayPlay license rate-limited; retry in a moment", status: 429)
        case 400 ... 599:
            return .requestFailed(message, status: status)
        default:
            return .invalidState(message)
        }
    }
}
