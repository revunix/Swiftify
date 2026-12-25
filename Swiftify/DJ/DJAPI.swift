//
//  DJAPI.swift
//  Swiftify
//
//  Spotify DJ: Lexicon pages for radio, playlist signals for typed requests,
//  and client-TTS narration audio.
//
//  Ported from rustify-core/src/dj.rs. The playback side (track metadata,
//  playability filtering, audio decoding) stays outside this module: a page
//  names track URIs and narrations in playback order.
//

import Foundation

/// Why a DJ request failed, with the message rustify shows for it.
///
/// `.unavailable`, `.noSession`, `.promptUnavailable`, `.noSongs` and
/// `.noNextSet` are definite answers about the account/offer; `.rateLimited`
/// and `.networkFailure` may pass on their own and should not clear the DJ's
/// known availability.
nonisolated enum DJError: Error, LocalizedError, Equatable {
    /// 403/404 from Spotify: the DJ is not offered to this account or region.
    case unavailable
    /// 429: Spotify is rate limiting the whole client.
    case rateLimited
    /// The response was not the JSON the DJ endpoints speak.
    case malformedResponse
    /// The typed request was empty, too long, or contained control characters.
    case invalidRequest
    /// Any other transport or server failure.
    case networkFailure(status: Int?)
    /// The session resolve named no `hm://` page.
    case noSession
    /// The page carried no playable song URIs.
    case noSongs
    /// The account has no `prompt` signal on offer.
    case promptUnavailable
    /// Spotify did not offer a `list-next-page` signal.
    case noNextSet

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "DJ is unavailable for this account or region."
        case .rateLimited:
            "Spotify is busy. Try again in a minute."
        case .malformedResponse:
            "Unexpected DJ response."
        case .invalidRequest:
            "Enter a request of 1–500 characters."
        case .networkFailure:
            "Couldn’t reach Spotify DJ. Try again."
        case .noSession:
            "Spotify did not return a DJ session."
        case .noSongs:
            "DJ returned no songs. Try another request."
        case .promptUnavailable:
            "Spotify hasn’t enabled DJ requests for this account."
        case .noNextSet:
            "DJ did not offer another set."
        }
    }

    /// Whether this answer is a definite refusal, as opposed to a failure that
    /// may pass. `available()` reports `false` only for `.unavailable`.
    var isPermanent: Bool {
        switch self {
        case .unavailable, .noSession, .noSongs, .promptUnavailable, .noNextSet:
            true
        case .rateLimited, .malformedResponse, .invalidRequest, .networkFailure:
            false
        }
    }
}

/// One DJ line, with everything needed to display it and to ask client-TTS for
/// its MP3.
///
/// `ssml` and `text` are both kept: `text` is `ssml` with tags and entities
/// stripped, matching rustify's `Clip.text`. `provider` and `voice` are the
/// raw wire strings from the page; the TTS request converts them to the enum
/// numbers and voice index.
nonisolated struct DJNarration: Sendable, Equatable {
    let ssml: String
    let text: String
    let title: String?
    let imageURL: URL?
    /// `tts_provider`, e.g. `CLOUD_TTS`, `OPENAI`.
    let provider: String
    /// Raw voice string, e.g. `VOICE1`.
    let voice: String

    init(
        ssml: String,
        text: String? = nil,
        title: String? = "DJ is speaking",
        imageURL: URL? = nil,
        provider: String = "",
        voice: String = "",
    ) {
        self.ssml = ssml
        self.text = text ?? DJWire.stripHTML(ssml)
        self.title = title
        self.imageURL = imageURL
        self.provider = provider
        self.voice = voice
    }

    /// Fulfills this line's speech through client-TTS and returns the MP3, or
    /// nil when Spotify did not answer with usable audio.
    ///
    /// A redirect to the audio CDN is followed without the bearer or client
    /// token, exactly as rustify's reqwest call is.
    func mp3(using credentials: SpotifyCredentials = .live) async -> Data? {
        await DJWire.fetchMP3(for: self, credentials: credentials)
    }
}

/// One slot in the DJ's playback order.
nonisolated enum DJItem: Sendable, Equatable {
    case track(uri: String)
    case narration(DJNarration)
}

/// A finished DJ page: interleaved tracks and narrations, and the cursor for
/// the next page, if Spotify offered one.
nonisolated struct DJPage: Sendable, Equatable {
    let items: [DJItem]
    let next: DJCursor?
}

/// Opaque continuation of a DJ session: a radio page URL, or the request
/// signals and already-heard ids that the next request page continues from.
nonisolated struct DJCursor: Sendable, Equatable {
    enum Source: Sendable, Equatable {
        case radio(url: URL)
        case request(revision: Data, action: Data, ids: [String], market: String)
    }

    let source: Source
}

/// The DJ network layer, over spclient.
nonisolated struct DJAPI: Sendable {
    static let playlistURI = "spotify:playlist:37i9dQZF1EYkqdzj48dyYq"
    static let playlistID = "37i9dQZF1EYkqdzj48dyYq"
    static let baseURL = "https://spclient.wg.spotify.com"

    private let credentials: SpotifyCredentials

    init(credentials: SpotifyCredentials = .live) {
        self.credentials = credentials
    }

    /// Whether the DJ playlist metadata is reachable for this account.
    ///
    /// `nil` means the check itself failed (offline, rate limit, a malformed
    /// answer), so a caller should keep its previous known state; `false` is a
    /// definite server refusal.
    func available() async -> Bool? {
        do {
            let page = try await list(market: "", signal: nil)
            return !DJWire.items(page).isEmpty
        } catch let error as DJError where error == .unavailable {
            return false
        } catch {
            return nil
        }
    }

    /// Resolves the interactive DJ session and loads its first radio page,
    /// including the welcome line when Spotify supplies one.
    func start() async throws -> DJPage {
        let sessionPath = "\(Self.baseURL)/\(DJWire.sessionPath)?contextUri=\(Self.playlistURI)&reason=interactive"
        guard let url = URL(string: sessionPath) else { throw DJError.malformedResponse }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let sent = try await send(request, reading: true)
        guard (200 ..< 300).contains(sent.status) else { throw Self.error(for: sent.status) }

        let session = try DJWire.decodeObject(sent.body)
        guard let rawPages = session["pages"] as? [Any],
              let rawFirst = rawPages.first as? [String: Any],
              let first = DJWire.pageURL(rawFirst["next_page_url"] as? String)
        else {
            throw DJError.noSession
        }
        let welcome = DJWire.metadata(session["metadata"] as? [String: Any], slot: "welcome")
        return try await radio(url: first, welcome: welcome)
    }

    /// Sends a typed request and returns the first page answering it, with the
    /// acknowledgement narration at the front and any intro/outro lines around
    /// their songs.
    func request(_ text: String, market: String? = nil) async throws -> DJPage {
        let input = try DJWire.textPayload(text)
        let market = market ?? ""

        var page = try await list(market: market, signal: nil)
        if DJWire.prompt(page) == nil {
            page = try await more(market: market, page: page)
        }
        guard var prompt = DJWire.prompt(page) else {
            throw DJError.promptUnavailable
        }
        prompt["clientPayload"] = input

        let response = try await list(
            market: market,
            signal: (
                revision: try DJWire.jsonFragment(page["revision"] ?? NSNull()),
                action: try DJWire.jsonFragment(prompt)
            )
        )
        // The ack lives on the signal response itself, not on a refilled page. When the
        // first song already carries its own slot-1 intro, Spotify repeats the request in
        // both lines; play the intro and keep the ack only when no intro exists.
        let ack = DJWire.auxiliary(attributes: response["attributes"] as? [String: Any], slot: 1)
        let pageAfter: [String: Any]
        if DJWire.items(response).isEmpty {
            pageAfter = try await more(market: market, page: response)
        } else {
            pageAfter = response
        }
        let firstSong = DJWire.items(pageAfter).first { DJWire.song($0) != nil }
        let firstIntro = firstSong.flatMap {
            DJWire.auxiliary(attributes: $0["attributes"] as? [String: Any], slot: 1)
        }
        return try await requested(
            market: market,
            page: pageAfter,
            previous: [],
            ack: firstIntro == nil ? ack : nil,
        )
    }

    /// Loads the page a cursor names.
    func next(_ cursor: DJCursor) async throws -> DJPage {
        switch cursor.source {
        case let .radio(url):
            return try await radio(url: url, welcome: nil)
        case let .request(revision, action, ids, market):
            let page = try await list(market: market, signal: (revision, action))
            return try await requested(market: market, page: page, previous: ids, ack: nil)
        }
    }

    /// Fetches a narration's MP3 through the API's credentials.
    func narrationAudio(_ narration: DJNarration) async -> Data? {
        await narration.mp3(using: credentials)
    }

    // MARK: - Radio pages

    private func radio(url: URL, welcome: DJNarration?) async throws -> DJPage {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let sent = try await send(request, reading: true)
        guard (200 ..< 300).contains(sent.status) else { throw Self.error(for: sent.status) }
        let page = try DJWire.decodeObject(sent.body)

        var lines: [(position: Int, line: DJNarration)] = []
        if let welcome {
            lines.append((0, welcome))
        }
        var uris: [String] = []
        for raw in (page["tracks"] as? [Any] ?? []).prefix(30) {
            guard let item = raw as? [String: Any], let uri = DJWire.song(item) else { continue }
            let i = uris.count * 3
            uris.append(uri)
            let metadata = item["metadata"] as? [String: Any]
            for (slot, position) in [("intro", i + 1), ("outro", i + 3)] {
                if let line = DJWire.metadata(metadata, slot: slot) {
                    lines.append((position, line))
                }
            }
        }

        let next: DJCursor?
        if let nextURL = DJWire.pageURL(page["next_page_url"] as? String),
           nextURL.absoluteString != url.absoluteString
        {
            next = DJCursor(source: .radio(url: nextURL))
        } else {
            next = nil
        }
        return try DJWire.assemble(uris: uris, narrations: lines, next: next)
    }

    // MARK: - Playlist signals

    /// One `playlist/v2` list or signal call.
    ///
    /// GET is a read (retried after a refused client token, a 5xx or a dropped
    /// connection); POST `/signals` is a write and is only retried after a
    /// refused client token, as `SpotifyCredentials.send` does. The credentials
    /// transport adds `Authorization` and `Client-Token` to both.
    private func list(
        market: String,
        signal: (revision: Data, action: Data)?,
    ) async throws -> [String: Any] {
        let suffix = signal == nil ? "" : "/signals"
        var urlString = "\(Self.baseURL)/playlist/v2/playlist/\(Self.playlistID)\(suffix)?format=json&product=0"
        if market.utf8.count == 2, market.utf8.allSatisfy({ Self.isASCIIAlpha($0) }) {
            urlString += "&country=\(market)"
        }
        guard let url = URL(string: urlString) else { throw DJError.malformedResponse }

        var request = URLRequest(url: url)
        request.setValue("true", forHTTPHeaderField: "spotify-list-player-enabled")
        request.setValue("audio-track, audio-episode, video-episode, audiobook", forHTTPHeaderField: "x-accept-list-items")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let sent: (body: Data, status: Int)
        if let signal {
            request.httpMethod = "POST"
            request.httpBody = DJWire.signalsBody(revision: signal.revision, action: signal.action)
            sent = try await send(request, reading: false, includeDesktopClientToken: true)
        } else {
            sent = try await send(request, reading: true, includeDesktopClientToken: true)
        }
        guard (200 ..< 300).contains(sent.status) else { throw Self.error(for: sent.status) }
        return try DJWire.decodeObject(sent.body)
    }

    private func more(market: String, page: [String: Any]) async throws -> [String: Any] {
        guard let action = DJWire.action(page["contents"] as? [String: Any], name: DJWire.nextAction) else {
            throw DJError.noNextSet
        }
        return try await list(
            market: market,
            signal: (
                revision: try DJWire.jsonFragment(page["revision"] ?? NSNull()),
                action: try DJWire.jsonFragment(action)
            )
        )
    }

    private func requested(
        market: String,
        page: [String: Any],
        previous: [String],
        ack: DJNarration?,
    ) async throws -> DJPage {
        var lines: [(position: Int, line: DJNarration)] = []
        if let ack {
            lines.append((0, ack))
        }
        var uris: [String] = []
        var ids: [String] = []

        for item in DJWire.items(page).prefix(100) {
            let attrs = item["attributes"] as? [String: Any] ?? [:]
            guard let uri = DJWire.song(item) else { continue }
            // rustify falls back to the uri when itemId is absent.
            let id = (attrs["itemId"] as? String) ?? uri
            let seen = previous.contains(id)
            ids.append(id)
            if seen { continue }

            let i = uris.count * 3
            uris.append(uri)
            for (slot, position) in [(1, i + 1), (2, i + 3)] {
                if let line = DJWire.auxiliary(attributes: attrs, slot: slot) {
                    lines.append((position, line))
                }
            }
        }

        let next: DJCursor?
        if let action = DJWire.action(page["contents"] as? [String: Any], name: DJWire.nextAction) {
            next = DJCursor(source: .request(
                revision: try DJWire.jsonFragment(page["revision"] ?? NSNull()),
                action: try DJWire.jsonFragment(action),
                ids: ids,
                market: market,
            ))
        } else {
            next = nil
        }
        return try DJWire.assemble(uris: uris, narrations: lines, next: next)
    }

    // MARK: - Transport

    private func send(
        _ request: URLRequest,
        reading: Bool,
        includeDesktopClientToken: Bool = false,
    ) async throws -> (body: Data, status: Int) {
        do {
            if let desktopToken = credentials.desktopClientToken {
                var request = request
                let failures = reading ? 2 : 1
                for attempt in 0 ..< failures {
                    let access = try await credentials.accessToken()
                    request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
                    request.setValue("Win32", forHTTPHeaderField: "App-Platform")
                    request.setValue(PlaybackClientTokenRequest.desktopVersion, forHTTPHeaderField: "Spotify-App-Version")
                    request.setValue(PlaybackClientTokenRequest.userAgent, forHTTPHeaderField: "User-Agent")
                    if includeDesktopClientToken {
                        request.setValue(try await desktopToken(), forHTTPHeaderField: "client-token")
                    }
                    let (data, response) = try await credentials.transport(request)
                    guard let http = response as? HTTPURLResponse else {
                        throw DJError.malformedResponse
                    }
                    if http.statusCode == 401, attempt == 0 {
                        try? await credentials.refreshAccessToken?()
                        if includeDesktopClientToken {
                            await credentials.invalidateDesktopClientToken?()
                        }
                        continue
                    }
                    return (data, http.statusCode)
                }
                throw DJError.networkFailure(status: 401)
            }
            let sent = reading ? try await credentials.read(request) : try await credentials.send(request)
            return (sent.body, sent.status)
        } catch let error as DJError {
            throw error
        } catch {
            throw DJError.networkFailure(status: nil)
        }
    }

    private static func error(for status: Int) -> DJError {
        switch status {
        case 403, 404:
            .unavailable
        case 429:
            .rateLimited
        default:
            .networkFailure(status: status)
        }
    }

    private static func isASCIIAlpha(_ byte: UInt8) -> Bool {
        (65 ... 90).contains(byte) || (97 ... 122).contains(byte)
    }
}

/// Wire helpers and pure page assembly, kept internal so tests can exercise
/// them without a network.
nonisolated enum DJWire {
    static let sessionPath = "lexicon-session-provider/context-resolve/v2/session"
    static let nextAction = "list-next-page"
    static let ttsURL = "\(DJAPI.baseURL)/client-tts/v1/fulfill"

    // MARK: - Payloads

    /// The base64-of-base64 prompt payload: inner protobuf `{1: text, 2: 2}`.
    static func textPayload(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.unicodeScalars.count <= 500,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else {
            throw DJError.invalidRequest
        }
        var writer = ProtobufWriter()
        writer.string(field: 1, trimmed)
        writer.varint(field: 2, 2)
        let inner = writer.data.base64EncodedString()
        return Data(inner.utf8).base64EncodedString()
    }

    /// `{"baseRevision":<revision>,"emittedSignals":[<action>]}` with both
    /// members already encoded as JSON fragments from the response.
    static func signalsBody(revision: Data, action: Data) -> Data {
        var body = Data("{\"baseRevision\":".utf8)
        body.append(revision)
        body.append(Data(",\"emittedSignals\":[".utf8))
        body.append(action)
        body.append(Data("]}".utf8))
        return body
    }

    // MARK: - Page URLs

    /// A trusted `next_page_url`: `hm://` + the session path + a non-empty
    /// tail with no `..` path traversal. Anything else is ignored.
    static func pageURL(_ nextPageURL: String?) -> URL? {
        guard let nextPageURL, nextPageURL.hasPrefix("hm://") else { return nil }
        let path = String(nextPageURL.dropFirst("hm://".count))
        guard path.hasPrefix(sessionPath) else { return nil }
        var tail = String(path.dropFirst(sessionPath.count))
        guard tail.hasPrefix("/") else { return nil }
        tail.removeFirst()
        guard !tail.isEmpty else { return nil }
        let beforeQuery = tail.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        guard !beforeQuery.contains("..") else { return nil }
        return URL(string: "\(DJAPI.baseURL)/\(path)")
    }

    // MARK: - JSON

    static func decodeObject(_ data: Data) throws -> [String: Any] {
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw DJError.malformedResponse
            }
            return object
        } catch let error as DJError {
            throw error
        } catch {
            throw DJError.malformedResponse
        }
    }

    /// Serializes one JSON value as a fragment. `JSONSerialization` only emits
    /// top-level fragments through `fragmentsAllowed` on newer systems, so a
    /// scalar is wrapped in an object and unwrapped again.
    static func jsonFragment(_ value: Any) throws -> Data {
        do {
            if value is [String: Any] || value is [Any] {
                return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
            }
            let wrapped = try JSONSerialization.data(withJSONObject: ["v": value], options: [.sortedKeys])
            let prefix = Data("{\"v\":".utf8)
            let suffix = Data("}".utf8)
            guard wrapped.starts(with: prefix), wrapped.suffix(suffix.count) == suffix else {
                throw DJError.malformedResponse
            }
            return wrapped.subdata(in: prefix.count ..< wrapped.count - suffix.count)
        } catch let error as DJError {
            throw error
        } catch {
            throw DJError.malformedResponse
        }
    }

    // MARK: - Page fields

    static func items(_ value: [String: Any]) -> [[String: Any]] {
        guard let contents = value["contents"] as? [String: Any],
              let items = contents["items"] as? [Any]
        else { return [] }
        return items.compactMap { $0 as? [String: Any] }
    }

    static func action(_ value: [String: Any]?, name: String) -> [String: Any]? {
        guard let signals = value?["availableSignals"] as? [Any] else { return nil }
        for raw in signals {
            guard let signal = raw as? [String: Any],
                  signal["identifier"] as? String == name
            else { continue }
            return signal
        }
        return nil
    }

    static func prompt(_ page: [String: Any]) -> [String: Any]? {
        for item in items(page) {
            if let action = action(item["attributes"] as? [String: Any], name: "prompt") {
                return action
            }
        }
        return nil
    }

    /// A 22-character base62 track id, with the `spotify:track:` prefix intact.
    static func song(_ value: [String: Any]) -> String? {
        guard let uri = value["uri"] as? String,
              uri.hasPrefix("spotify:track:")
        else { return nil }
        let id = uri.dropFirst("spotify:track:".count)
        let bytes = Array(id.utf8)
        guard bytes.count == 22, bytes.allSatisfy(isASCIIAlphanumeric) else { return nil }
        return uri
    }

    private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        (48 ... 57).contains(byte)
            || (65 ... 90).contains(byte)
            || (97 ... 122).contains(byte)
    }

    // MARK: - Narrations

    static func metadata(_ value: [String: Any]?, slot: String) -> DJNarration? {
        guard let value else { return nil }
        func field(_ key: String) -> String {
            value["narration.\(slot).\(key)"] as? String ?? ""
        }
        let ssml = field("ssml")
        guard !ssml.isEmpty else { return nil }
        let image = field("image")
        let imageURL = image.hasPrefix("https://i.scdn.co/") ? URL(string: image) : nil
        return DJNarration(
            ssml: ssml,
            imageURL: imageURL,
            provider: field("tts_provider"),
            voice: field("voice"),
        )
    }

    static func auxiliary(attributes: [String: Any]?, slot: Int) -> DJNarration? {
        guard let attributes,
              let formatAttributes = attributes["formatAttributes"] as? [Any],
              let entry = formatAttributes.compactMap({ $0 as? [String: Any] })
                  .first(where: { $0["key"] as? String == "auxiliary_media" }),
              let encoded = entry["value"] as? String,
              encoded.utf8.count <= 200_000,
              let data = Data(base64Encoded: encoded),
              let item = nested(data, tag: slot),
              let itemBody = nested(item, tag: 1),
              let wrapped = nested(itemBody, tag: 2),
              let tts = nested(wrapped, tag: 1)
        else { return nil }

        func text(_ tag: Int) -> String {
            guard let bytes = nested(tts, tag: tag) else { return "" }
            return String(decoding: bytes, as: UTF8.self)
        }
        let ssml = text(2)
        guard !ssml.isEmpty else { return nil }
        return DJNarration(
            ssml: ssml,
            provider: text(4),
            voice: text(3),
        )
    }

    private static func nested(_ data: Data, tag: Int) -> Data? {
        ProtobufReader.firstBytes(field: tag, in: data)
    }

    /// Interleaves songs at positions `3i + 2` with the narrations at their
    /// given positions; the first 12 narrations are kept, as rustify prefetches
    /// at most 12.
    static func assemble(
        uris: [String],
        narrations: [(position: Int, line: DJNarration)],
        next: DJCursor?,
    ) throws -> DJPage {
        guard !uris.isEmpty else { throw DJError.noSongs }

        // Insertion order breaks ties, matching Rust's stable sort over songs
        // first and lines appended after them.
        var entries: [(position: Int, order: Int, item: DJItem)] = []
        for (index, uri) in uris.enumerated() {
            entries.append((index * 3 + 2, entries.count, .track(uri: uri)))
        }
        for narration in narrations.prefix(12) {
            entries.append((narration.position, entries.count, .narration(narration.line)))
        }
        entries.sort { lhs, rhs in
            lhs.position == rhs.position ? lhs.order < rhs.order : lhs.position < rhs.position
        }
        return DJPage(items: entries.map { $0.item }, next: next)
    }

    // MARK: - SSML text

    static func stripHTML(_ input: String) -> String {
        var output = ""
        var inTag = false
        for character in input {
            switch character {
            case "<":
                inTag = true
            case ">":
                inTag = false
            default:
                if !inTag { output.append(character) }
            }
        }
        return decodeEntities(output.replacingOccurrences(of: "&nbsp;", with: " "))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ input: String) -> String {
        var output = ""
        var rest = input[...]

        while let amp = rest.firstIndex(of: "&") {
            output.append(contentsOf: rest[..<amp])
            rest = rest[amp...]
            guard let semicolon = rest.firstIndex(of: ";") else {
                output.append(contentsOf: rest)
                return output
            }
            let entity = rest[rest.index(after: rest.startIndex) ..< semicolon]
            let decoded: Character?
            switch entity {
            case "amp": decoded = "&"
            case "quot": decoded = "\""
            case "apos", "#x27", "#X27", "#39": decoded = "'"
            case "lt": decoded = "<"
            case "gt": decoded = ">"
            case "nbsp": decoded = " "
            default:
                if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                    decoded = UInt32(entity.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { Character(String($0)) }
                } else if entity.hasPrefix("#") {
                    decoded = UInt32(entity.dropFirst(), radix: 10).flatMap(Unicode.Scalar.init).map { Character(String($0)) }
                } else {
                    decoded = nil
                }
            }
            if let decoded {
                output.append(decoded)
                rest = rest[rest.index(after: semicolon)...]
            } else {
                output.append("&")
                rest = rest[rest.index(after: rest.startIndex)...]
            }
        }
        output.append(contentsOf: rest)
        return output
    }

    // MARK: - Client TTS

    /// The fulfill request body: `{2: ssml, 3: 5 (MP3), 5: voice,
    /// 6: provider, 7: 44100}`.
    static func ttsBody(for narration: DJNarration) -> Data {
        ProtobufWriter.message { writer in
            writer.string(field: 2, narration.ssml)
            writer.varint(field: 3, 5) // MP3
            writer.varint(field: 5, voiceNumber(narration.voice))
            writer.varint(field: 6, providerNumber(narration.provider))
            writer.varint(field: 7, 44100)
        }
    }

    private static func voiceNumber(_ voice: String) -> UInt64 {
        var remainder = voice[...]
        while remainder.hasPrefix("VOICE") {
            remainder = remainder.dropFirst("VOICE".count)
        }
        guard !remainder.isEmpty,
              remainder.utf8.allSatisfy({ (48 ... 57).contains($0) }),
              let number = UInt64(remainder)
        else { return 1 }
        return number
    }

    private static func providerNumber(_ provider: String) -> UInt64 {
        switch provider {
        case "CLOUD_TTS": 1
        case "READSPEAKER": 2
        case "POLLY": 3
        case "WELL_SAID": 4
        case "SONANTIC_DEPRECATED": 5
        case "OPENAI": 7
        case "SONANTIC_LARGE": 8
        case "ELEVEN_LABS": 9
        default: 6
        }
    }

    private struct SignedResponse {
        let data: Data
        let response: HTTPURLResponse
        let clientToken: String?
    }

    static func fetchMP3(for narration: DJNarration, credentials: SpotifyCredentials) async -> Data? {
        guard let url = URL(string: ttsURL) else { return nil }
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        post.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        post.httpBody = ttsBody(for: narration)

        do {
            var sent = try await signedAttempt(post, credentials: credentials)
            if isRefused(sent) {
                if let rejected = sent.clientToken {
                    await credentials.invalidateClientToken(rejected)
                }
                sent = try await signedAttempt(post, credentials: credentials)
            }

            let status = sent.response.statusCode
            if (300 ..< 400).contains(status) {
                guard let location = sent.response.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: url)?.absoluteURL,
                      let scheme = next.scheme?.lowercased(),
                      scheme == "https" || scheme == "http"
                else { return nil }
                // Deliberately unsigned: the audio CDN must not receive the
                // user's bearer or client token.
                var follow = URLRequest(url: next)
                follow.httpMethod = "GET"
                let (data, response) = try await credentials.transport(follow)
                guard let http = response as? HTTPURLResponse,
                      (200 ..< 300).contains(http.statusCode)
                else { return nil }
                return validAudio(data)
            }
            guard (200 ..< 300).contains(status) else { return nil }
            return validAudio(sent.data)
        } catch {
            return nil
        }
    }

    private static func validAudio(_ data: Data) -> Data? {
        guard !data.isEmpty, data.count <= 8_000_000 else { return nil }
        return data
    }

    private static func isRefused(_ sent: SignedResponse) -> Bool {
        let error = sent.response.value(forHTTPHeaderField: "client-token-error")
        return sent.response.statusCode == 401 || (error != nil && !(200 ..< 300).contains(sent.response.statusCode))
    }

    /// `SpotifyCredentials.attempt` does not expose response headers, and the
    /// TTS redirect's `Location` is needed. This mirrors its signing (the
    /// headers and both credentials) on the same transport, without logging
    /// either token.
    private static func signedAttempt(
        _ request: URLRequest,
        credentials: SpotifyCredentials,
    ) async throws -> SignedResponse {
        var signed = request
        signed.setValue(SpotifyCredentials.appPlatform, forHTTPHeaderField: "App-Platform")
        signed.setValue(SpotifyCredentials.origin, forHTTPHeaderField: "Origin")
        signed.setValue(SpotifyCredentials.origin, forHTTPHeaderField: "Referer")
        signed.setValue(SpotifyCredentials.userAgent, forHTTPHeaderField: "User-Agent")
        let bearer = try await credentials.accessToken()
        signed.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let token = try await credentials.clientToken()
        signed.setValue(token, forHTTPHeaderField: "Client-Token")
        let (data, response) = try await credentials.transport(signed)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return SignedResponse(data: data, response: http, clientToken: signed.value(forHTTPHeaderField: "Client-Token"))
    }
}
