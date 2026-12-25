//
//  LyricsService.swift
//  Swiftify
//
//  The playing track's lyrics: Spotify's own, then the open library's
//

import Foundation

/// One line of a song's lyrics and where it starts, in the recording's own milliseconds.
///
/// Lines carry no end: a line lasts until the next one, which is all the drawer needs to light
/// one at a time.
nonisolated struct LyricsLine: Equatable, Sendable {
    let startMs: Int
    let text: String
}

nonisolated struct Lyrics: Equatable, Sendable {
    let lines: [LyricsLine]
}

/// Loads the lyrics the Now Playing drawer draws, one track at a time.
///
/// **Two sources, in this order, and the first that has the track wins.** Spotify's
/// `color-lyrics` is the account's own — the same lines its client shows — and is line-timed
/// where it has them; LRCLIB is open, keyless and covers what Spotify never licensed, timed by
/// the line. A track neither knows is remembered as one, so the drawer does not ask again.
@MainActor
@Observable
final class LyricsService {
    private let spclient: SpclientAPI

    /// In-flight loads by track id, so two views asking for the same track share one request,
    /// and a load survives the view that started it (`InFlightRequests`).
    private let requests = InFlightRequests<Lyrics?>()

    /// What each track resolved to, absent lyrics included: the second look at the same track
    /// costs no request.
    private var cache: [String: Lyrics?] = [:]
    /// The order the cache filled in, so the oldest entries go first.
    private var loaded: [String] = []

    /// How many tracks' answers are kept. The drawer shows one at a time, and a queue walks
    /// through them, so this is only about the tracks just played.
    private static let cacheLimit = 40

    init(spclient: SpclientAPI = SpclientAPI()) {
        self.spclient = spclient
    }

    /// The track's lyrics, or nil when neither source has any. Throws when a source could not be
    /// asked: that is a failure to retry, not a track without lyrics.
    func lyrics(for track: Track) async throws -> Lyrics? {
        if cache.keys.contains(track.id) {
            return cache[track.id] ?? nil
        }

        let lyrics = try await requests.run(track.id) { [self] in
            try await fetch(track)
        }

        remember(lyrics, for: track.id)
        return lyrics
    }

    private func fetch(_ track: Track) async throws -> Lyrics? {
        // Spotify has none for this track, or would not answer: either way the open library is
        // asked next, and only its failure is a failure.
        do {
            if let lines = try await spotifyLines(track), !lines.isEmpty {
                debugLog("LyricsService", "\(track.id): Spotify's own lyrics, \(lines.count) lines")
                return Lyrics(lines: lines)
            }
        } catch {
            debugLog("LyricsService", "\(track.id): Spotify's lyrics refused — \(error)")
        }

        if let lines = try await lrclibLines(track), !lines.isEmpty {
            debugLog("LyricsService", "\(track.id): LRCLIB, \(lines.count) lines")
            return Lyrics(lines: lines)
        }

        debugLog("LyricsService", "\(track.id): no lyrics")
        return nil
    }

    private func remember(_ lyrics: Lyrics?, for id: String) {
        if cache.index(forKey: id) == nil {
            loaded.append(id)
        }
        cache[id] = lyrics

        while loaded.count > Self.cacheLimit, let oldest = loaded.first {
            loaded.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    // MARK: - Spotify

    private func spotifyLines(_ track: Track) async throws -> [LyricsLine]? {
        let answer = try await spclient.colorLyrics(trackId: track.id)
        guard let lines = answer.lyrics?.lines else { return nil }

        return lines.compactMap { line in
            guard let text = line.words, !text.isEmpty,
                  let startMs = line.startTimeMs.flatMap(Int.init)
            else {
                return nil
            }
            return LyricsLine(startMs: startMs, text: text)
        }
    }

    // MARK: - LRCLIB

    /// A recording as LRCLIB lists it.
    private struct LRCLIBRecord: Decodable {
        let duration: Double?
        let syncedLyrics: String?
    }

    /// **`/get` is exact and `/search` is not, so both are asked.** `/get` wants the length to
    /// agree within a couple of seconds and answers `404` otherwise; `/search` answers with the
    /// recordings it has, and the nearest one within four seconds is taken. A recording whose
    /// lyrics are not line-timed is no use to a synced drawer.
    private func lrclibLines(_ track: Track) async throws -> [LyricsLine]? {
        let seconds = Double(track.durationMs) / 1000

        var exact = URLComponents(string: "https://lrclib.net/api/get")
        exact?.queryItems = [
            URLQueryItem(name: "artist_name", value: track.artistName),
            URLQueryItem(name: "track_name", value: track.name),
            URLQueryItem(name: "duration", value: String(Int(seconds.rounded()))),
        ]

        if let url = exact?.url,
           let record = try? await lrclib(LRCLIBRecord.self, from: url),
           let lyrics = record.syncedLyrics.flatMap(LRCText.lines(from:))
        {
            return lyrics
        }

        var search = URLComponents(string: "https://lrclib.net/api/search")
        search?.queryItems = [
            URLQueryItem(name: "artist_name", value: track.artistName),
            URLQueryItem(name: "track_name", value: track.name),
        ]
        guard let searchURL = search?.url else { return nil }

        let records = try await lrclib([LRCLIBRecord].self, from: searchURL)
        let nearest = records
            .filter { record in record.syncedLyrics != nil && abs((record.duration ?? 0) - seconds) <= 4 }
            .min { abs(($0.duration ?? 0) - seconds) < abs(($1.duration ?? 0) - seconds) }

        return nearest?.syncedLyrics.flatMap(LRCText.lines(from:))
    }

    private func lrclib<Reply: Decodable>(_ type: Reply.Type, from url: URL) async throws -> Reply {
        var request = URLRequest(url: url)
        // LRCLIB asks that clients name themselves, and answers a curl default too.
        request.setValue("Swiftify (https://github.com/revunix/Swiftify)", forHTTPHeaderField: "User-Agent")
        debugLog("LyricsService", "[GET] \(url.absoluteString)")

        let session = await ProxySession.currentSession()
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        return try JSONDecoder().decode(Reply.self, from: data)
    }
}

// MARK: - LRC

/// The lines of an LRC file, which is what LRCLIB and most lyric libraries ship.
///
/// A row opens with one or more `[mm:ss.xx]` stamps — a chorus line sung three times carries
/// three, one per time it comes — and the tags a file opens with (`[ar:…]`, `[length:…]`,
/// `[offset:…]`) are not stamps at all, so they are skipped rather than read as minute 0.
nonisolated enum LRCText {
    /// `[mm:ss.xx]`, and `[mm:ss.xxx]` or `[mm:ss]`, which some libraries write.
    private static let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)

    static func lines(from lrc: String) -> [LyricsLine]? {
        var lines: [LyricsLine] = []

        for row in lrc.split(whereSeparator: \.isNewline) {
            let text = String(row)
            let whole = NSRange(text.startIndex..., in: text)
            let ns = text as NSString

            var end = 0
            var starts: [Int] = []

            // Only the stamps a row opens with are its own; one further in belongs to the words.
            for match in stamp.matches(in: text, range: whole) {
                guard match.range.location == end else { break }
                end = match.range.location + match.range.length

                let minutes = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Int(ns.substring(with: match.range(at: 2))) ?? 0
                var fraction = 0
                if match.range(at: 3).location != NSNotFound {
                    let digits = ns.substring(with: match.range(at: 3))
                    fraction = (Int(digits) ?? 0) * (digits.count == 1 ? 100 : digits.count == 2 ? 10 : 1)
                }

                starts.append((minutes * 60 + seconds) * 1000 + fraction)
            }

            let words = String(text.utf16.dropFirst(end).reduce(into: "") { $0.append(Character(UnicodeScalar($1)!)) })
                .trimmingCharacters(in: .whitespaces)
            guard !starts.isEmpty, !words.isEmpty else { continue }

            for startMs in starts {
                lines.append(LyricsLine(startMs: startMs, text: words))
            }
        }

        guard !lines.isEmpty else { return nil }
        return lines.sorted { $0.startMs < $1.startMs }
    }
}
