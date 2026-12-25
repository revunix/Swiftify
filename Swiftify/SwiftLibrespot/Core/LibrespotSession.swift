//
//  LibrespotSession.swift
//  SwiftLibrespot
//
//  Main session coordinator: dealer WebSocket and SPIRC.
//

import Combine
import Foundation

/// Connection state for the Spotify session
public nonisolated enum SessionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case failed(String)
}

/// Coordinator for one Spotify login.
///
/// Owns the two long-lived pieces of a session — the dealer WebSocket and the Spirc
/// controller — and forwards their events. Reconnection rebuilds both from the same
/// credentials.
public actor LibrespotSession {
    // MARK: - Properties

    public private(set) var state: SessionState = .disconnected

    public let deviceInfo: DeviceInfo

    /// Whether this Mac may play for the account. The native player streams over spclient, so
    /// the token is all a session needs.
    public private(set) var streams = true

    /// What the session's requests are signed with, from the current or most recent login.
    /// Kept across disconnections so a reconnect does not need it handed in again, and
    /// cleared on logout via `forgetCredentials()`: it is the mark of a signed-in account,
    /// which a recovery must find before it reconnects.
    private var credentials: SpotifyCredentials?

    private var resolvedEndpoints: ResolvedEndpoints?
    private var dealerConnection: DealerConnection?
    private var spircController: SpircController?

    // MARK: - Events

    enum Event: Sendable {
        case state(SessionState)
        /// A cluster Spirc adopted, pushed by the dealer or returned by PutState.
        case cluster(SpircController.ClusterState)
        /// A player command sent to this device over connect-state.
        case command(SpircRemoteCommand)
    }

    /// The session's states and what Spirc hears, for one consumer, in the
    /// order they happened. Starts with the state the session is created in.
    nonisolated let events: AsyncStream<Event>
    private nonisolated let eventSink: AsyncStream<Event>.Continuation

    // MARK: - Initialization

    public init(deviceInfo: DeviceInfo) {
        self.deviceInfo = deviceInfo
        (events, eventSink) = AsyncStream.makeStream(of: Event.self)
        eventSink.yield(.state(state))
        debugLog("LibrespotSession", "Session created for device: \(deviceInfo.deviceName)")
    }

    deinit {
        eventSink.finish()
    }

    // MARK: - Connection Management

    /// Connects the dealer and registers this Mac on Spotify Connect at `volume`, the logical
    /// one (0…65535).
    func connect(signing credentials: SpotifyCredentials, volume: UInt32) async throws {
        self.credentials = credentials

        updateState(.connecting)

        do {
            resolvedEndpoints = try await APResolver().resolve()

            guard let dealerHost = resolvedEndpoints?.dealers.first else {
                throw LibrespotError.connectionFailed("No dealers available")
            }
            guard let spclientHost = resolvedEndpoints?.spclients.first else {
                throw LibrespotError.connectionFailed("No spclient hosts available")
            }

            dealerConnection = DealerConnection(
                endpoint: dealerHost,
                credentials: credentials,
                spclientHost: spclientHost,
                deviceId: deviceInfo.deviceId,
            )
            try await dealerConnection!.connect()

            // The dealer is the other half of the session, and losing it is
            // just as fatal: no cluster updates, no remote commands.
            await dealerConnection!.setCloseHandler { [weak self] in
                guard let self else { return }
                Task { await self.handleTransportLost() }
            }

            spircController = SpircController(
                deviceInfo: deviceInfo,
                dealerConnection: dealerConnection!,
                volume: volume,
            )
            try await spircController!.initialize()
            setupSpircSubscriptions()

            updateState(.connected)
        } catch {
            updateState(.failed(error.localizedDescription))
            throw error
        }
    }

    /// Disconnects everything but remembers the credentials, so the client's
    /// recovery can `connect` again without them being handed in a second
    /// time — used around system sleep.
    ///
    /// - Parameter stopped: what played here, for Spirc to report paused
    ///   before the disconnect; see `SpircController.shutdown(stopped:)`.
    public func disconnect(stopped: SpircController.SpircPlayerState? = nil) async {
        await spircController?.shutdown(stopped: stopped)
        await dealerConnection?.disconnect()

        spircController = nil
        dealerConnection = nil
        resolvedEndpoints = nil

        updateState(.disconnected)
    }

    /// Forgets credentials entirely — logout. A later recovery finds nothing
    /// to reconnect with rather than resurrecting a signed-out account.
    public func forgetCredentials() {
        credentials = nil
    }

    /// The dealer socket died on its own. Only a *connected* session reacts: a
    /// disconnect already in flight owns the transition.
    func handleTransportLost() {
        guard state == .connected else { return }
        debugLog("LibrespotSession", "Transport lost")
        updateState(.failed("Connection lost"))
        Task { [weak self] in await self?.disconnect() }
    }

    // MARK: - State Management

    private func updateState(_ newState: SessionState) {
        state = newState
        eventSink.yield(.state(newState))
    }

    // MARK: - Session Info

    public var isConnected: Bool {
        state == .connected
    }

    /// The credentials to reconnect with, while the account is signed in; see `credentials`.
    var currentCredentials: SpotifyCredentials? {
        credentials
    }

    /// SPClient host for track metadata and CDN resolution.
    public var spclientHost: String? {
        resolvedEndpoints?.spclients.first
    }

    // MARK: - SPIRC Events (forwarded from SpircController)

    private var spircSubscriptions: Set<AnyCancellable> = []

    /// Spirc sends synchronously from its own actor, so forwarding each value
    /// as it comes keeps Spirc's order. Its cluster subject replays the one
    /// that answered registration, which a quiet account never gets pushed.
    private func setupSpircSubscriptions() {
        spircSubscriptions.removeAll()
        guard let spirc = spircController else { return }

        spirc.clusterStatePublisher
            .compactMap(\.self)
            .sink { [eventSink] in eventSink.yield(.cluster($0)) }
            .store(in: &spircSubscriptions)

        spirc.commands
            .sink { [eventSink] in eventSink.yield(.command($0)) }
            .store(in: &spircSubscriptions)
    }

    // MARK: - Direct Access

    /// Forwards locally-produced playback state to Spirc so other devices see it.
    func reportLocalPlayerState(_ state: SpircController.SpircPlayerState?, active: Bool) async {
        await spircController?.updateLocalPlayerState(state, active: active)
    }

    /// Forwards the logical volume to Spirc, which reports it on this device.
    func reportLocalVolume(_ volume: UInt32) async {
        await spircController?.updateVolume(volume)
    }

    /// Tells Spirc whether this device still holds playback.
    func reportLocalActive(_ active: Bool) async {
        await spircController?.setActive(active)
    }

    /// Tells Spirc that playback stopped here, and where; see `SpircController.release(stopped:)`.
    func releaseLocalPlayback(stopped: SpircController.SpircPlayerState?) async {
        await spircController?.release(stopped: stopped)
    }
}
