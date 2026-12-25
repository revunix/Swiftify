//
//  WidgetNowPlaying.swift
//  Swiftify and SwiftifyWidgets
//
//  The one thing the app and its widget agree on: what plays, and what a button asks for.
//

import Foundation

/// What the widget draws: one snapshot of the playback, as the app last answered.
nonisolated struct WidgetNowPlaying: Codable, Equatable, Sendable {
    var title: String
    var artist: String
    var album: String?
    var artworkURL: URL?
    var isPlaying: Bool
    var positionMs: Int
    var durationMs: Int?
    var canPrevious: Bool
    var canNext: Bool
    /// When the app built this. The widget keeps it so a paused entry's clock does not move.
    var updatedAt: Date

    /// Nothing has played yet, or the app is signed out.
    var isEmpty: Bool { title.isEmpty }

    static let idle = WidgetNowPlaying(
        title: "",
        artist: "",
        album: nil,
        artworkURL: nil,
        isPlaying: false,
        positionMs: 0,
        durationMs: nil,
        canPrevious: false,
        canNext: false,
        updatedAt: .distantPast,
    )

    /// The sample a widget gallery draws before anything has been fetched.
    static let placeholder = WidgetNowPlaying(
        title: "Song",
        artist: "Artist",
        album: "Album",
        artworkURL: nil,
        isPlaying: true,
        positionMs: 74_000,
        durationMs: 213_000,
        canPrevious: true,
        canNext: true,
        updatedAt: .distantPast,
    )

    /// Equal when the same song plays the same way. A position tick is not a reason to reload
    /// the widget: it draws one frame, not a clock.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.artist == rhs.artist && lhs.album == rhs.album
            && lhs.artworkURL == rhs.artworkURL && lhs.isPlaying == rhs.isPlaying
            && lhs.durationMs == rhs.durationMs
            && lhs.canPrevious == rhs.canPrevious && lhs.canNext == rhs.canNext
            && lhs.isEmpty == rhs.isEmpty
    }
}

/// What a widget button asks the app to do.
nonisolated enum WidgetCommand: String, Sendable {
    case playPause
    case next
    case previous
}

/// The app's side of the widget: a loopback listener with one answer and a few commands.
///
/// **Not an App Group.** The widget extension is sandboxed and shares nothing with the app's
/// containers. A loopback port reaches the running app from inside that sandbox with only the
/// standard network client entitlement, and the app needs no group of its own — which is one
/// less capability to provision for every release.
nonisolated enum WidgetWire {
    static let port: UInt16 = 47_831
    static let baseURL = URL(string: "http://127.0.0.1:\(port)")!

    static var stateURL: URL { baseURL.appending(path: "state") }

    /// The current cover, as bytes. Served by the app: the widget asks one local port for
    /// everything it draws, and needs no picture host of its own.
    static var artworkURL: URL { baseURL.appending(path: "artwork") }

    static func commandURL(_ command: WidgetCommand) -> URL {
        baseURL.appending(path: command.rawValue)
    }

    static func encode(_ value: WidgetNowPlaying) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try? encoder.encode(value)
    }

    static func decode(_ data: Data) -> WidgetNowPlaying? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetNowPlaying.self, from: data)
    }

    // MARK: - What the widget draws when the app cannot answer

    /// The widget's own sandbox container, as the bundle id lays it out.
    ///
    /// **Not an App Group.** The app is not sandboxed, so it may write here directly, and the
    /// widget may read its own container without any group entitlement — one capability less to
    /// provision for a release. What is written is only what the widget draws: the loopback port
    /// stays the way a button reaches the app.
    static let widgetBundleIdentifier = "rvdh.Swiftify.Widgets"

    static var widgetDocuments: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(
                path: "Library/Containers/\(widgetBundleIdentifier)/Data/Documents",
                directoryHint: .isDirectory,
            )
    }

    static var sharedStateFile: URL { widgetDocuments.appending(path: "nowplaying.json") }
    static var sharedCoverFile: URL { widgetDocuments.appending(path: "cover.jpg") }

    /// Writes the snapshot, and the cover it names, for the times the app is asleep or closed
    /// and the widget's request goes unanswered.
    static func write(state: WidgetNowPlaying, cover: Data?) {
        let manager = FileManager.default
        try? manager.createDirectory(at: widgetDocuments, withIntermediateDirectories: true)
        if let cover {
            try? cover.write(to: sharedCoverFile, options: .atomic)
        } else {
            try? manager.removeItem(at: sharedCoverFile)
        }
        if let data = encode(state) {
            try? data.write(to: sharedStateFile, options: .atomic)
        }
    }

    static func readState() -> WidgetNowPlaying? {
        guard let data = try? Data(contentsOf: sharedStateFile) else { return nil }
        return decode(data)
    }

    static func readCover() -> Data? {
        try? Data(contentsOf: sharedCoverFile)
    }
}

/// The widget's client for that listener.
///
/// Short timeouts, deliberately: the app is either listening or not, and a widget has to draw.
nonisolated enum WidgetBridgeClient {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 4
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// The app's answer, or nil when it is not running or signed in.
    static func state() async -> WidgetNowPlaying? {
        var request = URLRequest(url: WidgetWire.stateURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return WidgetWire.decode(data)
        } catch {
            return nil
        }
    }

    /// Asks the app for one transport command. Nothing is read back: the widget's next timeline
    /// reload, and the app's own reload on the state change, show the result.
    static func send(_ command: WidgetCommand) async {
        var request = URLRequest(url: WidgetWire.commandURL(command))
        request.httpMethod = "POST"
        request.setValue("0", forHTTPHeaderField: "Content-Length")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        _ = try? await session.data(for: request)
    }

    /// The current cover's bytes, or nil while there is none.
    static func artwork() async -> Data? {
        var request = URLRequest(url: WidgetWire.artworkURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        // The app may still be fetching this cover from Spotify on the first ask.
        request.timeoutInterval = 8
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              !data.isEmpty,
              data.count < 8_000_000
        else {
            return nil
        }
        return data
    }
}
