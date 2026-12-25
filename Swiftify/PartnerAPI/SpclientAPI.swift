//
//  SpclientAPI.swift
//  Swiftify
//
//  The REST half of the client's own API, at spclient.wg.spotify.com, and the image upload
//  beside it.
//

import Foundation

nonisolated enum SpclientError: Error, LocalizedError {
    case invalidId(String)
    case preflightRejected(Int)
    case requestFailed(Int, String)
    case malformedResponse
    /// A library write asked for before the profile loaded. The rootlist is addressed by the
    /// account's own username, so there is no way to name it yet.
    case accountUnknown

    var errorDescription: String? {
        switch self {
        case let .invalidId(id):
            "\(id) is not a Spotify id"
        case .accountUnknown:
            "Your account has not finished loading"
        case let .preflightRejected(status):
            "Spotify rejected the preflight (HTTP \(status))"
        case let .requestFailed(status, detail):
            detail.isEmpty
                ? "Spotify rejected the request (HTTP \(status))"
                : "Spotify rejected the request (HTTP \(status)): \(detail)"
        case .malformedResponse:
            "The Spotify response could not be read"
        }
    }

    /// **Spotify declining, rather than something being wrong.**
    ///
    /// A connect-state command can fail because the target device or the current playback
    /// state does not permit it, and neither is a fault the user can act on:
    ///
    /// - `403 skip_to_prev_restricted / no_prev_track` — Previous with nothing behind it.
    /// - `400 DEVICE_DOES_NOT_SUPPORT_COMMAND` — an iPhone will not take a remote volume
    ///   change, which is iOS policy rather than a Spotify one.
    ///
    /// Measured on 2026-08-13: thirteen of twenty-eight commands in one session came back this
    /// way, every one of them a control the user had pressed deliberately. Reporting them as
    /// errors makes the app look broken while it is behaving correctly.
    var isDeclined: Bool {
        guard case let .requestFailed(status, detail) = self else { return false }

        return (status == 403 && detail.contains("restricted"))
            || detail.contains("DEVICE_DOES_NOT_SUPPORT_COMMAND")
    }

    /// Whether this is Spotify saying there is nothing before the current track.
    var isNoPreviousTrack: Bool {
        guard case let .requestFailed(_, detail) = self else { return false }
        return detail.contains("no_prev_track")
    }
}

/// Track metadata as `metadata/4` returns it.
///
/// Deliberately a partial view. The endpoint returns considerably more than this — licensor
/// uuids, catalogue insertion dates, per-format file ids — and decoding fields nothing reads
/// only creates work when Spotify adds another one.
nonisolated struct SpclientTrack: Decodable, Sendable {
    struct Artist: Decodable, Sendable {
        let gid: String?
        let name: String?
    }

    struct Album: Decodable, Sendable {
        struct CoverGroup: Decodable, Sendable {
            struct Image: Decodable, Sendable {
                let fileId: String?
                let width: Int?
                let height: Int?

                enum CodingKeys: String, CodingKey {
                    case fileId = "file_id"
                    case width
                    case height
                }
            }

            let image: [Image]?
        }

        let gid: String?
        let name: String?
        let coverGroup: CoverGroup?

        enum CodingKeys: String, CodingKey {
            case gid
            case name
            case coverGroup = "cover_group"
        }
    }

    /// Where the track may play. Asked for with `market=from_token`, the answer is already the
    /// account's: a track its market does not have lists a restriction allowed in no country.
    struct Restriction: Decodable, Sendable {
        let countriesAllowed: String?
        /// The tiers it is for, as librespot reads them; none named in any answer seen.
        let catalogues: [String]?

        enum CodingKeys: String, CodingKey {
            case countriesAllowed = "countries_allowed"
            case catalogues = "catalogue_str"
        }

        /// Whether it keeps a Premium account, the only kind that plays here, from the track
        /// everywhere. One for another tier does not, as librespot counts only the account's.
        var withholds: Bool {
            countriesAllowed == "" && catalogues.map { $0.contains("premium") } != false
        }
    }

    /// Another release of the track that does play in the account's market, which Spotify's
    /// clients play in its place: relinking. Only whether there is one matters here.
    struct Alternative: Decodable, Sendable {}

    let gid: String?
    let name: String?
    let album: Album?
    let artist: [Artist]?
    let duration: Int?
    let number: Int?
    let discNumber: Int?
    let restriction: [Restriction]?
    let alternative: [Alternative]?

    enum CodingKeys: String, CodingKey {
        case gid
        case name
        case album
        case artist
        case duration
        case number
        case discNumber = "disc_number"
        case restriction
        case alternative
    }

    var artistNames: [String] {
        (artist ?? []).compactMap(\.name)
    }

    /// Whether Spotify withholds the track from the account: a restriction allows it nowhere,
    /// and no alternative plays in its place.
    ///
    /// Measured 2026-10-01 on 52 tracks of a library: 18 had `countries_allowed: ""`, 17 of them
    /// with an alternative, and those play, relinked. The one without was "Girlfriend (feat.
    /// Dâm-Funk)", which pathfinder calls `COUNTRY_RESTRICTED` and which has no file to play.
    var isWithheld: Bool {
        (restriction ?? []).contains(where: \.withholds) && (alternative ?? []).isEmpty
    }
}

/// `color-lyrics/v2/track/<id>`: the lyrics Spotify draws in its own player.
///
/// `syncType` is `LINE_SYNCED` where each line carries a `startTimeMs`, and `UNSYNCED` where the
/// words arrive untimed — the drawer draws the first and has nothing to do with the second.
/// Both timestamps are strings of milliseconds, and `endTimeMs` is `"0"` in every answer seen, so
/// a line's length is the distance to the next one.
nonisolated struct SpclientLyrics: Decodable, Sendable {
    struct Line: Decodable, Sendable {
        let startTimeMs: String?
        let words: String?
    }

    struct Payload: Decodable, Sendable {
        let syncType: String?
        let lines: [Line]?
    }

    let lyrics: Payload?
}

/// A track's tempo and key, as `extended-metadata`'s audio attributes extension (222) carries them.
///
/// BPM is Spotify's analysis of the recording and is always finite and positive when a value
/// exists. The key is a place on the Camelot wheel, like `"8A"`, and is empty when Spotify has
/// not named one; the colour is Spotify's own `#RRGGBB` for that wheel position, when present.
nonisolated struct TrackAudioAttributes: Equatable, Sendable {
    let bpm: Double
    let key: String
    let keyColor: UInt32?

    /// The compact label the player bar shows: `BPM 128 · 8A`, or `128 BPM` when there is no key.
    /// A Camelot key is at most three characters; a longer string is cut so the badge stays small.
    var displayText: String {
        let rounded = Int(bpm.rounded())
        return key.isEmpty ? "\(rounded) BPM" : "BPM \(rounded) · \(key.prefix(4))"
    }

    /// The value of a track's audio attributes extension, or nil when it carries no usable tempo.
    ///
    /// The shape matches rustify's `parse_tempo`: BPM is fixed64 field 1; field 2 is a key
    /// message whose field 3 is the Camelot wheel, with the key in field 1 and its colour in
    /// field 2. An empty or malformed extension reads as no attributes.
    init?(extensionValue value: Data) {
        let fields = ProtobufReader.fields(in: value)
        guard let bpmField = fields.first(where: { $0.number == 1 && $0.wireType == 1 }) else {
            return nil
        }

        let bpm = Double(bitPattern: bpmField.value)
        guard bpm.isFinite, bpm > 0 else { return nil }

        let camelot = ProtobufReader.firstBytes(field: 2, in: value)
            .flatMap { ProtobufReader.firstBytes(field: 3, in: $0) } ?? Data()
        let key = ProtobufReader.firstString(field: 1, in: camelot) ?? ""
        let color = ProtobufReader.firstString(field: 2, in: camelot).flatMap(Self.hexColor)

        self.bpm = bpm
        self.key = key
        self.keyColor = color
    }

    /// Parses a batched `extended-metadata` response and returns the attributes for `uri`.
    static func parse(_ raw: Data, matching uri: String) -> TrackAudioAttributes? {
        for entry in entries(in: raw) where entry.uri == uri {
            if let attributes = TrackAudioAttributes(extensionValue: entry.value) {
                return attributes
            }
        }
        return nil
    }

    /// Every `(uri, extension value)` pair in a batched response: `raw[2][3][2]` names the URI
    /// and `raw[2][3][3][2]` is the extension's own payload.
    private static func entries(in raw: Data) -> [(uri: String, value: Data)] {
        var found: [(uri: String, value: Data)] = []
        for array in ProtobufReader.fields(in: raw) where array.number == 2 && array.wireType == 2 {
            for dataField in ProtobufReader.fields(in: array.bytes) where dataField.number == 3 && dataField.wireType == 2 {
                let data = dataField.bytes
                guard let uriBytes = ProtobufReader.firstBytes(field: 2, in: data),
                      let any = ProtobufReader.firstBytes(field: 3, in: data),
                      let value = ProtobufReader.firstBytes(field: 2, in: any)
                else { continue }
                found.append((String(decoding: uriBytes, as: UTF8.self), value))
            }
        }
        return found
    }

    /// `#RRGGBB` to 0xRRGGBB; anything else is no colour.
    private static func hexColor(_ text: String) -> UInt32? {
        guard text.hasPrefix("#") else { return nil }
        let digits = text.dropFirst()
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(digits, radix: 16)
    }
}

/// Reads metadata and contexts from `spclient.wg.spotify.com`, and writes playlists and Connect
/// commands there; a playlist's cover image goes up to `image-upload.spotify.com`.
///
/// Same two credentials as `PartnerAPI` — bearer plus client token — but plain REST rather than
/// persisted queries, which makes this the more stable half to depend on: there are no query
/// hashes to rotate, and an entity comes back whole rather than field-selected.
nonisolated struct SpclientAPI: Sendable {
    static let baseURL = URL(string: "https://spclient.wg.spotify.com/")!

    typealias Transport = SpotifyCredentials.Transport

    private let credentials: SpotifyCredentials

    init(credentials: SpotifyCredentials = .live) {
        self.credentials = credentials
    }

    /// Track metadata for a base62 id, the form the rest of the app uses.
    func track(id: String) async throws -> SpclientTrack {
        guard let gid = SpotifyGID.gid(fromBase62: id) else {
            throw SpclientError.invalidId(id)
        }

        let url = Self.baseURL.appending(path: "metadata/4/track/\(gid)")
        debugLog("SpclientAPI", "[GET] \(url.absoluteString)")
        return try await decode(SpclientTrack.self, from: get(url))
    }

    /// The track's lyrics, as the web player's cards ask for them.
    ///
    /// A track Spotify has no lyrics for answers `404`, which is a "no" rather than a fault; the
    /// caller reads it as one and falls through to the open sources.
    func colorLyrics(trackId: String) async throws -> SpclientLyrics {
        let url = Self.baseURL.appending(path: "color-lyrics/v2/track/\(trackId)")
        debugLog("SpclientAPI", "[GET] \(url.absoluteString)")
        return try await decode(SpclientLyrics.self, from: get(url))
    }

    /// The track's tempo and key, from spclient's `extended-metadata` audio attributes extension
    /// (kind 222). The request is the desktop client's protobuf shape, signed like every other
    /// spclient call, and `nil` for a track Spotify has not analyzed or will not answer for
    /// (401, 403 or 404). Other failures throw, so a caller does not remember a fault as "none".
    func audioAttributes(trackId: String) async throws -> TrackAudioAttributes? {
        let id: String
        if trackId.hasPrefix("spotify:") {
            guard let parsed = SpotifyURI.trackId(from: trackId), !parsed.isEmpty else {
                throw SpclientError.invalidId(trackId)
            }
            id = parsed
        } else {
            id = trackId
        }
        guard !id.isEmpty, !id.contains(":") else {
            throw SpclientError.invalidId(trackId)
        }

        let uri = "spotify:track:\(id)"
        let body = ProtobufWriter.message { outer in
            outer.message(field: 2) { entry in
                entry.string(field: 1, uri)
                entry.message(field: 2) { query in
                    query.varint(field: 1, 222)
                }
            }
        }

        let url = Self.baseURL.appending(path: "extended-metadata/v0/extended-metadata")
        debugLog("SpclientAPI", "[POST] \(url.absoluteString) audio attributes for \(uri)")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue("application/protobuf", forHTTPHeaderField: "Accept")

        do {
            let response = try await send(request, reading: true)
            return TrackAudioAttributes.parse(response, matching: uri)
        } catch SpclientError.requestFailed(let status, _) where status == 401 || status == 403 || status == 404 {
            debugLog("SpclientAPI", "Audio attributes unavailable for \(uri) (HTTP \(status))")
            return nil
        }
    }

    /// How many metadata requests are allowed to be in the air at once.
    ///
    /// `metadata/4` addresses one entity per request, where the Web API's `/v1/tracks` took
    /// fifty ids at a time, so a queue hydration that was one request is now one per track.
    /// Capped rather than unbounded: a fifty-track batch fired at once is a burst Spotify has
    /// no reason to tolerate, and the waves cost little when the requests are small.
    ///
    /// The batching endpoint the real client uses for this is `extended-metadata`, which is
    /// protobuf (`plans/done/single-grant-partner-api.md`, task 6). Move this there if the
    /// request volume ever shows up.
    static let metadataConcurrency = 8

    /// Track metadata for many ids, keyed by the id that was asked for.
    ///
    /// Ids Spotify has no track for are absent from the result rather than an error, matching
    /// what `/v1/tracks` did with its positional nulls — callers read the absence as "asked,
    /// and there is nothing". Every other failure throws, because `TrackService` remembers an
    /// absent id and stops asking for it: a request that failed for a reason that might not
    /// recur must not be recorded as a track that does not exist.
    func tracks(ids: [String]) async throws -> [String: SpclientTrack] {
        guard !ids.isEmpty else { return [:] }

        var found: [String: SpclientTrack] = [:]

        for start in stride(from: 0, to: ids.count, by: Self.metadataConcurrency) {
            let wave = ids[start ..< min(start + Self.metadataConcurrency, ids.count)]

            try await withThrowingTaskGroup(of: (String, SpclientTrack?).self) { group in
                for id in wave {
                    group.addTask { try await (id, trackIfPresent(id: id)) }
                }
                for try await (id, track) in group {
                    guard let track else { continue }

                    found[id] = track
                }
            }
        }

        return found
    }

    /// Nil for the two cases that mean "there is no such track", so they can be told apart
    /// from a request that merely failed.
    private func trackIfPresent(id: String) async throws -> SpclientTrack? {
        do {
            return try await track(id: id)
        } catch let SpclientError.requestFailed(status, _) where status == 404 {
            return nil
        } catch SpclientError.invalidId {
            return nil
        }
    }

    // MARK: - Connect state

    /// Sends a player command to the device currently holding playback.
    ///
    /// Replaces the `/me/player/*` transport endpoints. `from` is this app's own device id and
    /// `to` is the active one — and the source segment is **not validated**: the backend derives
    /// it from the session, which is why librespot's own transfer passes its own id for both
    /// sides. Measured with three different `from` values on 2026-08-13, all accepted.
    func sendCommand(_ command: ConnectCommand, from: String, to: String) async throws {
        try await send(
            method: "POST",
            path: "connect-state/v1/player/command/from/\(from)/to/\(to)",
            body: ConnectCommandEnvelope(command),
        )
    }

    /// Hands playback to `to`.
    ///
    /// `POST /connect-state/v1/connect/transfer/from/{from}/to/{to}`, the call
    /// librespot makes (`SpClient::transfer`). Its own path again, beside
    /// volume rather than among the player commands, and no body in the plain
    /// case — librespot passes `None` for the optional `TransferRequest`.
    ///
    /// **The backend does not check `from`**: naming the same device on both
    /// sides pulls playback to it from whichever device holds it, which is how
    /// librespot takes over. With nobody active it hands `to` the last playback,
    /// which is how Play starts Soloist (`PlaybackViewModel.resume`).
    ///
    /// This replaces a `PUT /me/player` on `api.spotify.com`, which could never
    /// have worked: the only token this app holds comes from the desktop client
    /// id, and that id is answered with 429 by every Web API endpoint — see
    /// `KeymasterAuth.clientId`.
    func transferPlayback(from: String, to: String) async throws {
        try await send(
            method: "POST",
            path: "connect-state/v1/connect/transfer/from/\(from)/to/\(to)",
            encoded: nil,
        )
    }

    /// Sets a remote device's volume. Its own path and its own verb, unlike every other command.
    func setVolume(percent: Int, from: String, to: String) async throws {
        try await send(
            method: "PUT",
            path: "connect-state/v1/connect/volume/from/\(from)/to/\(to)",
            body: ConnectVolume(percent: percent),
        )
    }

    // MARK: - Playback settings

    /// The quality Spotify has stored for a Connect device (`PlaybackSettings`). A POST, but a
    /// read, so asked again after a failure that may pass.
    func audioQuality(deviceId: String) async throws -> AudioQuality? {
        let response = try await send(
            method: "POST",
            path: PlaybackSettings.path + "GetDeviceSettings",
            encoded: PlaybackSettings.readRequest(deviceId: deviceId),
            format: "application/x-protobuf",
            reading: true,
        )
        return PlaybackSettings.quality(in: response)
    }

    /// Volume normalization and the equalizer Spotify has stored for a Connect device.
    func deviceSound(deviceId: String) async throws -> DeviceSound? {
        let response = try await send(
            method: "POST",
            path: PlaybackSettings.path + "GetDeviceSettings",
            encoded: PlaybackSettings.readRequest(deviceId: deviceId),
            format: "application/x-protobuf",
            reading: true,
        )
        return PlaybackSettings.sound(in: response)
    }

    /// Turns volume normalization on or off for a device.
    func setNormalize(_ isOn: Bool, deviceId: String) async throws {
        try await writeDeviceValue(
            body: PlaybackSettings.writeBoolRequest(field: PlaybackSettings.Field.normalize, value: isOn, deviceId: deviceId),
        )
    }

    /// Switches the device's equalizer on or off.
    func setEqualizerEnabled(_ isOn: Bool, deviceId: String) async throws {
        try await writeDeviceValue(
            body: PlaybackSettings.writeBoolRequest(
                field: PlaybackSettings.Field.equalizerEnabled,
                value: isOn,
                deviceId: deviceId,
            ),
        )
    }

    /// Sets one equalizer band's gain in dB; `band` is 0 to 5, low shelf first.
    func setEqualizerGain(_ gain: Float, band: Int, deviceId: String) async throws {
        let field = PlaybackSettings.Field.equalizerGains[band]
        try await writeDeviceValue(
            body: PlaybackSettings.writeFloatRequest(field: field, value: gain, deviceId: deviceId),
        )
    }

    private func writeDeviceValue(body: Data) async throws {
        try await send(
            method: "POST",
            path: PlaybackSettings.path + "WriteDeviceValue",
            encoded: body,
            format: "application/x-protobuf",
        )
    }

    /// Stores the quality a Connect device streams at; it plays at it from the next song.
    func setAudioQuality(_ quality: AudioQuality, deviceId: String) async throws {
        try await send(
            method: "POST",
            path: PlaybackSettings.path + "WriteDeviceValue",
            encoded: PlaybackSettings.writeRequest(quality, deviceId: deviceId),
            format: "application/x-protobuf",
        )
    }

    // MARK: - Context resolve

    /// The tracks queueing `uri` means: the track itself, or the tracks of the album or playlist
    /// it names, which go to the device that plays one connect-state command each
    /// (`PlaybackViewModel.addToQueue`). `deviceId` is the session's own device, which the
    /// resolver is asked for.
    ///
    /// "Play next" on an album or a playlist hands over the context's uri. It used to be
    /// enqueued as it was, so the player was later asked to load an album as a track, failed,
    /// and stopped playback there.
    func queueableTracks(for uri: String, deviceId: String) async throws -> [String] {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = SpotifyURI.trackId(from: trimmed) {
            return ["spotify:track:\(id)"]
        }
        return try await resolveContext(trimmed, deviceId: deviceId).tracks
    }

    /// How many of a context's pages are fetched at most. An album or a playlist comes whole
    /// well within it: a 150-track playlist came in one page.
    private static let pageLimit = 10

    /// An ordered track list resolved from a context uri.
    struct ResolvedContext: Sendable {
        var tracks: [String]
        /// The page after these tracks, where the resolve stopped short of the end.
        var nextPageUrl: String?
    }

    /// Resolves an album or playlist uri into its tracks, via spclient's context resolver — the
    /// same source Spotify's own clients use, and one that handles every context shape uniformly.
    ///
    /// Its next pages are followed, up to `pageLimit` pages in all, and the page after them named
    /// as `nextPageUrl`. A later page that fails leaves the pages before it; only the first
    /// failing fails the resolve.
    func resolveContext(_ contextUri: String, deviceId: String) async throws -> ResolvedContext {
        let encodedUri = contextUri.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? contextUri

        var context = try await contextPage("/context-resolve/v1/\(encodedUri)?device_id=\(deviceId)")
        for _ in 1 ..< Self.pageLimit {
            guard let next = context.nextPageUrl else { break }
            do {
                let page = try await contextPage(Self.nextPagePath(next))
                context.tracks += page.tracks
                context.nextPageUrl = page.nextPageUrl
            } catch where !(error is CancellationError) {
                debugLog("SpclientAPI", "Context page failed, keeping \(context.tracks.count) track(s): \(error)")
                context.nextPageUrl = nil
                break
            }
        }

        debugLog("SpclientAPI", "Context resolved: \(context.tracks.count) track(s)\(context.nextPageUrl == nil ? "" : ", more to come")")
        return context
    }

    /// One page of a context, at `path` of spclient. A read, so asked again after a refused
    /// client token or a failure that may pass, as `get` is, but without its preflight and
    /// `market`, which the resolver was never sent.
    private func contextPage(_ path: String) async throws -> ResolvedContext {
        guard let url = URL(string: path, relativeTo: Self.baseURL)?.absoluteURL else {
            throw SpclientError.malformedResponse
        }
        debugLog("SpclientAPI", "[GET] \(url.absoluteString.prefix(120))")
        var request = URLRequest(url: url)
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20

        let sent = try await credentials.read(request)
        guard sent.status == 200 else {
            debugLog("SpclientAPI", "Context resolve failed (HTTP \(sent.status)): \(String(decoding: sent.body.prefix(200), as: UTF8.self))")
            throw SpclientError.requestFailed(sent.status, String(decoding: sent.body.prefix(300), as: UTF8.self))
        }
        return Self.parseContextReport(sent.body)
    }

    /// Where a context's next page is asked for. An `hm://` url names a path of spclient's own,
    /// as librespot's `get_next_page` and go-librespot's `hmRequestUrl` read it: asked of the
    /// resolver, one was answered 404, and failed the whole resolve (2026-10-02). Anything else
    /// goes through the resolver.
    static func nextPagePath(_ url: String) -> String {
        guard url.hasPrefix("hm://") else { return "/context-resolve/v1/\(url)" }
        return "/" + url.dropFirst("hm://".count)
    }

    /// Parses the context resolver's answer. Despite the protobuf `Accept` header the endpoint
    /// replies **JSON**: `{metadata, pages: [{tracks: [{uri, uid}], next_page_url}], uri}`.
    static func parseContextReport(_ data: Data) -> ResolvedContext {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ResolvedContext(tracks: [])
        }

        var tracks: [String] = []
        var nextPageUrl: String?

        // A next page fetched at its `hm://` url is one page of its own, `{tracks, next_page_url}`,
        // as go-librespot's `loadPage` reads it.
        let pages = json["pages"] as? [[String: Any]] ?? [json]
        for page in pages {
            let pageTracks = page["tracks"] as? [[String: Any]] ?? []
            tracks += pageTracks.compactMap { $0["uri"] as? String }
            if nextPageUrl == nil {
                nextPageUrl = page["next_page_url"] as? String
            }
        }

        return ResolvedContext(tracks: tracks, nextPageUrl: nextPageUrl)
    }

    // MARK: - Playlist attributes

    /// Creates a playlist and answers its id.
    ///
    /// **The new playlist is not in the library yet.** Creating it and listing it are separate
    /// writes here, where `POST /me/playlists` did both — see `PlaylistService`, which follows
    /// this with `addToLibrary`.
    func createPlaylist(name: String, description: String? = nil) async throws -> String {
        let data = try await send(
            method: "POST",
            path: "playlist/v2/playlist",
            body: PlaylistCreation(name: name, description: description),
        )

        guard let id = try SpotifyURI.id(from: decode(PlaylistCreationReply.self, from: data).uri) else {
            throw SpclientError.malformedResponse
        }

        return id
    }

    /// Renames a playlist, changes its description, or both. A nil field is left alone.
    func changePlaylistAttributes(
        id: String,
        name: String? = nil,
        description: String? = nil,
    ) async throws {
        try await changePlaylist(id: id, .attributes(name: name, description: description))
    }

    /// One change to a playlist's own attributes.
    private func changePlaylist(id: String, _ op: PlaylistOp) async throws {
        try await send(method: "POST", path: "playlist/v2/playlist/\(id)/changes", body: PlaylistListChanges(op))
    }

    // MARK: - Playlist cover

    /// Where a playlist's cover image goes up, as the web player sends it (2026-10-02).
    static let imageUploadURL = URL(string: "https://image-upload.spotify.com/v4/playlist")!

    /// Sets a playlist's cover to `jpeg`, in the three requests the web player makes
    /// (2026-10-02):
    /// 1. the image itself to `image-upload`, which answers a token;
    /// 2. the token to the playlist's `register-image`, which answers the image's id;
    /// 3. that id as the playlist's `picture`, in the change a rename sends.
    func changePlaylistCover(id: String, jpeg: Data) async throws {
        var upload = URLRequest(url: Self.imageUploadURL)
        upload.httpMethod = "POST"
        upload.httpBody = jpeg
        upload.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        upload.setValue("application/json", forHTTPHeaderField: "Accept")
        let uploaded = try await decode(ImageUploadReply.self, from: send(upload))

        let registered = try await send(method: "POST", path: "playlist/v2/playlist/\(id)/register-image", body: uploaded)
        try await changePlaylist(id: id, .picture(decode(RegisteredImage.self, from: registered).picture))
    }

    /// Takes a playlist's cover away, as the web player's "Remove photo" does.
    func removePlaylistCover(id: String) async throws {
        try await changePlaylist(id: id, .removePicture)
    }

    /// `image-upload`'s answer, and `register-image`'s body: the token that names the upload.
    private struct ImageUploadReply: Codable {
        let uploadToken: String
    }

    /// `register-image`'s answer: the image's id, as the playlist's `picture` takes it.
    private struct RegisteredImage: Decodable {
        let picture: String
    }

    private func decode<Reply: Decodable>(_: Reply.Type, from data: Data) throws -> Reply {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw SpclientError.malformedResponse
        }
        return reply
    }

    /// Adds a playlist to the user's library — which is what following one is.
    func addPlaylistToLibrary(username: String, playlistId: String) async throws {
        try await changeRootlist(username: username, .add(uris: [Self.uri(playlistId)]))
    }

    /// Drops a playlist from the user's library.
    ///
    /// **This is also how a playlist is deleted**, and the Web API said as much in its own way:
    /// `DELETE /playlists/{id}/followers` was the call for both. A playlist the user owns is not
    /// destroyed by it — it leaves their rootlist, and anyone else following it keeps it.
    func removePlaylistFromLibrary(username: String, playlistId: String) async throws {
        try await changeRootlist(username: username, .remove(uris: [Self.uri(playlistId)]))
    }

    /// The library's rootlist as Spotify holds it: playlists and folders in order.
    ///
    /// The web player asks with this `decorate` list, which is what makes the answer carry each
    /// entry's attributes as well as the list's revision (mirrorfm's client sends the same).
    func rootlist(username: String) async throws -> Rootlist {
        let urlString = "\(Self.baseURL.absoluteString)playlist/v2/user/\(username)/rootlist?decorate=revision%2Clength%2Cattributes%2Ctimestamp%2Cowner"
        debugLog("SpclientAPI", "[GET] \(urlString)")

        guard let url = URL(string: urlString) else {
            throw SpclientError.malformedResponse
        }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body = try await send(request, reading: true)

        guard let rootlist = try? JSONDecoder().decode(Rootlist.self, from: body) else {
            throw SpclientError.malformedResponse
        }
        debugLog("SpclientAPI", "rootlist: \(rootlist.uris.count) entries, revision \(rootlist.revision ?? "none")")
        return rootlist
    }

    /// Moves one rootlist entry to another place, by index — the form the web player's own
    /// reorder takes. Both indices are positions in the list the caller read a moment before.
    func moveInRootlist(
        username: String,
        from: Int,
        to: Int,
        length: Int = 1,
        baseRevision: String? = nil,
    ) async throws {
        try await changeRootlist(
            username: username,
            .move(fromIndex: from, length: length, toIndex: to),
            baseRevision: baseRevision,
        )

        #if DEBUG
        // The reply says the change was taken, not where the entry ended up. Reading the order
        // back says that, and a move is otherwise invisible until another client shows it.
        if let order = try? await rootlist(username: username) {
            let position = order.uris.indices.contains(to) ? order.uris[to] : "past the end"
            debugLog("SpclientAPI", "rootlist move \(from) → \(to): now \(position) of \(order.uris.count)")
            debugLog("SpclientAPI", "rootlist order: \(order.uris.prefix(40).joined(separator: " | "))")
        }
        #endif
    }

    private func changeRootlist(
        username: String,
        _ op: PlaylistOp,
        baseRevision: String? = nil,
    ) async throws {
        let changes = PlaylistListChanges(op, baseRevision: baseRevision)
        let encoded = try JSONEncoder().encode(changes)
        debugLog("SpclientAPI", "rootlist change body: \(String(decoding: encoded, as: UTF8.self))")

        let body = try await send(
            method: "POST",
            path: "playlist/v2/user/\(username)/rootlist/changes",
            encoded: encoded,
        )
        // The answer carries the revision the service applied. Logged because a move is the one
        // op whose effect cannot be seen here: a body it ignores is still answered `200`.
        debugLog("SpclientAPI", "rootlist \(op.kind) answered \(String(decoding: body.prefix(400), as: UTF8.self))")
    }

    private static func uri(_ playlistId: String) -> String {
        "spotify:playlist:\(playlistId)"
    }

    /// The one request shape the write endpoints take: JSON in, status out.
    ///
    /// No preflight and no `market`, unlike `get` below: these are not catalogue reads, and the
    /// probe established that a bare authorized request is accepted. Failure is reported by
    /// status code rather than in the body — `404 DEVICE_NOT_FOUND` when a command's target is
    /// gone — so unlike the pathfinder mutations there is no 200-that-means-no to unpick.
    ///
    /// The response body is handed back for the callers that need it; the connect commands
    /// answer with an ack id nothing reads and discard it.
    @discardableResult
    private func send(
        method: String,
        path: String,
        body: some Encodable & Sendable,
    ) async throws -> Data {
        try await send(method: method, path: path, encoded: JSONEncoder().encode(body))
    }

    /// A request to spclient with a ready body, or none: `connect-state`'s transfer takes no
    /// payload in the common case, and an empty JSON object is not the same request. `format`
    /// is what the body is in and what the answer is asked in: JSON, or protobuf for
    /// playback-settings. `reading` marks a POST that only reads, which may be asked again.
    @discardableResult
    private func send(
        method: String,
        path: String,
        encoded: Data?,
        format: String = "application/json",
        reading: Bool = false,
    ) async throws -> Data {
        var request = URLRequest(url: Self.baseURL.appending(path: path))
        request.httpMethod = method
        request.httpBody = encoded
        request.setValue(format, forHTTPHeaderField: "Accept")
        if encoded != nil {
            request.setValue(format, forHTTPHeaderField: "Content-Type")
        }
        return try await send(request, reading: reading)
    }

    /// Any request but a plain GET, to any of the client's hosts: an image upload goes to its
    /// own. The caller sets its headers. A write is sent once (after a refused client token,
    /// twice); a read is asked again after a failure that may pass, too.
    private func send(_ request: URLRequest, reading: Bool = false) async throws -> Data {
        let method = request.httpMethod ?? "GET", path = request.url?.path ?? ""
        debugLog("SpclientAPI", "[\(method)] \(request.url?.absoluteString ?? "")")

        let sent = try await reading ? credentials.read(request) : credentials.send(request)

        guard (200 ..< 300).contains(sent.status) else {
            debugLog(
                "SpclientAPI",
                "\(method) \(path) failed (HTTP \(sent.status)): \(String(decoding: sent.body.prefix(200), as: UTF8.self))",
            )
            throw SpclientError.requestFailed(
                sent.status,
                String(decoding: sent.body.prefix(300), as: UTF8.self),
            )
        }

        return sent.body
    }

    // MARK: - Transport

    private func get(_ url: URL) async throws -> Data {
        // A read, so one that fails in a way that may pass is asked for again; `send`'s writes
        // are not.
        let sent = try await credentials.retryingPassingFailures {
            try await credentials.retryingRefusedToken { try await getOnce(url) }
        }

        guard sent.status == 200 else {
            throw SpclientError.requestFailed(sent.status, "")
        }

        return sent.body
    }

    private func getOnce(_ url: URL) async throws -> SpotifyCredentials.Attempt {
        // The desktop client's web view sends a CORS preflight before these, and this endpoint
        // is served to that origin — so the sequence is mimicked rather than the request sent
        // bare. libspot does the same before metadata/4.
        try await preflight(url)

        var request = URLRequest(url: Self.withMarket(url))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        debugLog("SpclientAPI", "[GET] \(request.url?.absoluteString ?? url.absoluteString)")

        return try await credentials.attempt(request)
    }

    func preflight(_ url: URL) async throws {
        var request = URLRequest(url: Self.withMarket(url))
        request.httpMethod = "OPTIONS"
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("GET", forHTTPHeaderField: "Access-Control-Request-Method")
        request.setValue(
            "app-platform,authorization,client-token,spotify-app-version",
            forHTTPHeaderField: "Access-Control-Request-Headers",
        )
        request.setValue(SpotifyCredentials.origin, forHTTPHeaderField: "Origin")
        request.setValue(SpotifyCredentials.origin + "/", forHTTPHeaderField: "Referer")

        debugLog("SpclientAPI", "[OPTIONS] \(request.url?.absoluteString ?? url.absoluteString)")

        let (_, response) = try await credentials.transport(request)
        guard let http = response as? HTTPURLResponse else {
            throw SpclientError.malformedResponse
        }
        guard http.statusCode < 400 else {
            throw SpclientError.preflightRejected(http.statusCode)
        }
    }

    /// `market=from_token` resolves the catalogue against the account rather than the caller's
    /// IP, which is what makes the response match what the user can actually play.
    static func withMarket(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        guard !items.contains(where: { $0.name == "market" }) else { return url }
        items.append(URLQueryItem(name: "market", value: "from_token"))
        components.queryItems = items
        return components.url ?? url
    }
}

/// Base62 ids to the hex "gid" spclient addresses entities by.
///
/// `spotify:track:6rqhFgbbKwnb9MLmUQDhG6` is the same 16 bytes as
/// `metadata/4/track/d49fcea6…`, written in a different base. The Web API speaks the first
/// form and spclient the second, so everything crossing between them passes through here.
nonisolated enum SpotifyGID {
    private static let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    static func gid(fromBase62 id: String) -> String? {
        guard !id.isEmpty, id.count <= 22 else { return nil }

        // 16 bytes, big-endian, built by repeated multiply-and-add. Avoids needing 128-bit
        // arithmetic, which Swift has no native type for.
        var bytes = [UInt8](repeating: 0, count: 16)

        for character in id {
            guard let digit = alphabet.firstIndex(of: character) else { return nil }

            var carry = digit
            for index in stride(from: bytes.count - 1, through: 0, by: -1) {
                let value = Int(bytes[index]) * 62 + carry
                bytes[index] = UInt8(value & 0xFF)
                carry = value >> 8
            }

            // Anything left over does not fit in 16 bytes, so it was never a Spotify id.
            guard carry == 0 else { return nil }
        }

        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// The inverse, for the gids spclient uses to *reference* entities.
    ///
    /// A track's metadata names its album and artists by gid, and `AppStore` keys them by
    /// base62, so a track fetched here cannot link anywhere without this. Nil rather than a
    /// best effort on anything that is not 32 hex characters: a mangled id addresses some
    /// other entity, and a nil album id merely leaves a track unlinked.
    static func base62(fromGID gid: String) -> String? {
        guard gid.count == 32 else { return nil }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var index = gid.startIndex
        while index < gid.endIndex {
            let next = gid.index(index, offsetBy: 2)
            guard let byte = UInt8(gid[index ..< next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }

        // Long division by 62 over the 16 bytes, least significant digit first, for the same
        // reason the forward direction multiplies: Swift has no 128-bit integer.
        var digits: [Character] = []
        while bytes.contains(where: { $0 != 0 }) {
            var remainder = 0
            for position in bytes.indices {
                let accumulated = remainder << 8 | Int(bytes[position])
                bytes[position] = UInt8(accumulated / 62)
                remainder = accumulated % 62
            }
            digits.append(alphabet[remainder])
        }

        // Spotify ids are a fixed 22 characters, zero-padded — `0000000000000000000001` is a
        // real id shape, and trimming it to "1" would not resolve.
        while digits.count < 22 {
            digits.append("0")
        }

        return String(digits.reversed())
    }
}
