//
//  WidgetBridgeServer.swift
//  Swiftify
//
//  Answers the widget what plays, and takes the buttons it pressed.
//

import Foundation
import Network
import WidgetKit

/// The app's end of the widget bridge: a loopback HTTP listener with one answer and three
/// commands.
///
/// **Why a socket.** A widget runs in its own sandboxed process and cannot read the app's
/// memory, files or keychain. What it can do is open a connection to the running app, which
/// is what happens here: `GET /state` answers with the current playback, and `POST
/// /playPause`, `/next` and `/previous` are the widget's buttons.
///
/// The app is what plays, so it is running whenever there is anything to show. With the window
/// closed and nothing playing the listener still answers, and the widget shows "Nothing
/// playing" instead of an offline state.
@MainActor
final class WidgetBridgeServer {
    static let shared = WidgetBridgeServer()

    /// The listener's queue, so accepts and reads never queue behind the main actor's work.
    private nonisolated static let queue = DispatchQueue(label: "rvdh.Swiftify.widget-bridge")

    private var listener: NWListener?
    private var publishTask: Task<Void, Never>?
    private var lastPublished: WidgetNowPlaying?
    /// Holds the app out of App Nap while the bridge runs: an idle, windowless app is throttled,
    /// and that is exactly when the desktop widget asks.
    private var activity: NSObjectProtocol?

    /// Starts listening, and the loop that tells WidgetKit when the song or its state changed.
    /// Called once, at launch.
    func start() {
        guard listener == nil else { return }

        let parameters = NWParameters.tcp
        // Loopback only: this answers this Mac's widget, not the network.
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: WidgetWire.port)!,
        )
        parameters.allowLocalEndpointReuse = true

        do {
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { connection in
                Self.accept(connection)
            }
            listener.stateUpdateHandler = { state in
                if case let .failed(error) = state {
                    debugLog("WidgetBridge", "Listener failed: \(error)")
                }
            }
            listener.start(queue: Self.queue)
            self.listener = listener
        } catch {
            debugLog("WidgetBridge", "Could not listen on \(WidgetWire.port): \(error)")
        }

        // Without this the app naps while another app is in front: its loopback answers slow
        // down past the widget's timeout, and the widget draws the empty cover.
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Answer the widget",
            )
        }

        publishTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self?.publishIfChanged()
            }
        }

        // One write now, so the widget has something to draw before the first change.
        publish()
    }

    // MARK: - What plays

    /// The playback as the widget draws it.
    func snapshot() -> WidgetNowPlaying {
        let player = PlaybackViewModel.shared
        guard let track = player.currentTrack else { return .idle }
        return WidgetNowPlaying(
            title: track.name,
            artist: track.artistName,
            album: track.albumName,
            artworkURL: track.images.mediumURL,
            isPlaying: player.isPlaying,
            positionMs: Int(player.interpolatedPositionMs),
            durationMs: player.displayedDurationMs.map { Int($0) },
            canPrevious: player.currentTrackUri != nil,
            canNext: player.canSkipNext,
            updatedAt: Date(),
        )
    }

    /// Reloads the widget's timelines when what it draws changed, not on every position tick.
    private func publishIfChanged() {
        guard snapshot() != lastPublished else { return }
        publish()
    }

    private func publish() {
        let snapshot = snapshot()
        lastPublished = snapshot

        // The file is what the widget draws while the app cannot answer; write it, then ask
        // WidgetKit to redraw. The cover is fetched here so the widget never waits for Spotify.
        Task {
            let cover = await WidgetArtworkCache.shared.data(for: snapshot.artworkURL)
            WidgetWire.write(state: snapshot, cover: cover)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: - What the buttons ask for

    private func perform(_ command: WidgetCommand) {
        let player = PlaybackViewModel.shared
        switch command {
        case .playPause:
            if player.isPlaying {
                player.pause()
            } else {
                player.resume()
            }
        case .next:
            player.next()
        case .previous:
            player.previous()
        }
        publish()
    }

    // MARK: - HTTP

    private nonisolated static func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    /// Reads until the request's headers are complete, then answers and closes. Every route here
    /// is a `GET` or a bodyless `POST`, so the headers are the whole request.
    private nonisolated static func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { data, _, isComplete, error in
            var buffer = buffer
            if let data {
                buffer.append(data)
            }

            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                route(head, on: connection)
            } else if error != nil || isComplete || buffer.count > 32_768 {
                connection.cancel()
            } else {
                receive(on: connection, buffer: buffer)
            }
        }
    }

    private nonisolated static func route(_ head: String, on connection: NWConnection) {
        let line = head.split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = line.split(separator: " ")
        let method = parts.count > 0 ? String(parts[0]) : ""
        let path = parts.count > 1
            ? String(parts[1].split(separator: "?").first ?? "/")
            : "/"

        switch (method, path) {
        case ("GET", "/state"):
            Task { @MainActor in
                let body = WidgetWire.encode(WidgetBridgeServer.shared.snapshot()) ?? Data()
                respond(on: connection, status: "200 OK", contentType: "application/json", body: body)
            }

        case ("GET", "/health"):
            respond(on: connection, status: "200 OK", contentType: "text/plain", body: Data("ok".utf8))

        case ("GET", "/artwork"):
            Task { @MainActor in
                let url = WidgetBridgeServer.shared.snapshot().artworkURL
                let data = await WidgetArtworkCache.shared.data(for: url)
                respond(
                    on: connection,
                    status: data == nil ? "404 Not Found" : "200 OK",
                    contentType: "image/jpeg",
                    body: data ?? Data(),
                )
            }

        case ("POST", let commandPath):
            guard let command = WidgetCommand(rawValue: String(commandPath.dropFirst())) else {
                respond(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
                return
            }
            Task { @MainActor in
                WidgetBridgeServer.shared.perform(command)
                respond(on: connection, status: "204 No Content", contentType: "text/plain", body: Data())
            }

        default:
            respond(on: connection, status: "404 Not Found", contentType: "text/plain", body: Data())
        }
    }

    private nonisolated static func respond(
        on connection: NWConnection,
        status: String,
        contentType: String,
        body: Data,
    ) {
        let head = "HTTP/1.1 \(status)\r\n"
            + "Content-Type: \(contentType)\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Connection: close\r\n\r\n"
        var response = Data(head.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

/// Covers fetched for the widget, kept for a while: a playing widget asks again every 30
/// seconds, and it is the same picture each time.
actor WidgetArtworkCache {
    static let shared = WidgetArtworkCache()

    private var entries: [URL: Data] = [:]
    private var order: [URL] = []

    func data(for url: URL?) async -> Data? {
        guard let url else { return nil }
        if let cached = entries[url] {
            return cached
        }
        let session = await ProxySession.currentSession()
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < 8_000_000
        else {
            return nil
        }
        entries[url] = data
        order.append(url)
        if order.count > 12 {
            entries[order.removeFirst()] = nil
        }
        return data
    }
}

