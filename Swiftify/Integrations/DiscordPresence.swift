//
//  DiscordPresence.swift
//  Swiftify
//
//  Discord Rich Presence over the desktop app's local IPC socket: framing and payload helpers,
//  and the connection that sends what plays.
//

import Darwin
import Foundation

/// Discord's local IPC protocol: a little-endian Int32 opcode and length before each JSON
/// payload, over a Unix domain socket (`discord-ipc-N`).
nonisolated enum DiscordIPC {
    static let opcodeHandshake: Int32 = 0
    static let opcodeFrame: Int32 = 1
    static let opcodeClose: Int32 = 2
    static let opcodePing: Int32 = 3
    static let opcodePong: Int32 = 4

    /// Frames larger than this are refused rather than buffered.
    static let maxPayloadSize = 1 << 20

    struct Frame: Equatable, Sendable {
        let opcode: Int32
        let payload: Data
    }

    /// One frame: opcode, payload length and payload, all little-endian for the header.
    static func frame(opcode: Int32, payload: Data = Data()) -> Data {
        var data = Data(capacity: 8 + payload.count)
        appendLittleEndian(UInt32(bitPattern: opcode), to: &data)
        appendLittleEndian(UInt32(payload.count), to: &data)
        data.append(payload)
        return data
    }

    /// Parses every complete frame at the front of `data` and returns what is left for the next
    /// read. A partial header or payload stays in the remainder.
    static func parseFrames(from data: Data) -> (frames: [Frame], remainder: Data) {
        var frames: [Frame] = []
        var offset = 0
        while data.count - offset >= 8 {
            guard let rawOpcode = readLittleEndian(data, at: offset),
                  let rawLength = readLittleEndian(data, at: offset + 4)
            else { break }
            let length = Int(rawLength)
            guard length <= maxPayloadSize, offset + 8 + length <= data.count else { break }
            let start = data.startIndex + offset + 8
            let payload = data.subdata(in: start ..< (start + length))
            frames.append(Frame(opcode: Int32(bitPattern: rawOpcode), payload: payload))
            offset += 8 + length
        }
        let remainder = offset == 0 ? data : data.subdata(in: (data.startIndex + offset) ..< data.endIndex)
        return (frames, remainder)
    }

    /// A Discord application ID is 17 to 20 ASCII digits. Empty means the integration is off.
    static func validClientID(_ raw: String) -> Bool {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (17 ... 20).contains(id.count) else { return false }
        return id.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The handshake frame for `clientID`, or nil when the ID is not usable.
    static func handshake(clientID: String) -> Data? {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validClientID(id) else { return nil }
        let object: [String: Any] = ["v": 1, "client_id": id]
        guard let payload = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return frame(opcode: opcodeHandshake, payload: payload)
    }

    /// Discord limits a Rich Presence field to 128 characters.
    static func truncate(_ value: String, limit: Int = 128) -> String {
        value.count <= limit ? value : String(value.prefix(limit))
    }

    static func activityObject(for activity: DiscordActivity) -> [String: Any] {
        var object: [String: Any] = [
            "details": truncate(activity.details),
            // Listening, as Spotify shows its own presence.
            "type": 2,
        ]
        let state = truncate(activity.state)
        if !state.isEmpty {
            object["state"] = state
        }
        if let start = activity.startTimestamp {
            var timestamps = ["start": start]
            if let end = activity.endTimestamp, end > start {
                timestamps["end"] = end
            }
            object["timestamps"] = timestamps
        }
        if let image = activity.largeImage, !image.isEmpty {
            object["assets"] = ["large_image": image]
        }
        return object
    }

    /// The `SET_ACTIVITY` JSON. A nil activity sends `null`, which clears what Discord shows.
    static func activityCommand(activity: DiscordActivity?, pid: Int32, nonce: String) -> Data? {
        var args: [String: Any] = ["pid": Int(pid)]
        if let activity {
            args["activity"] = activityObject(for: activity)
        } else {
            args["activity"] = NSNull()
        }
        let command: [String: Any] = [
            "cmd": "SET_ACTIVITY",
            "args": args,
            "nonce": nonce,
        ]
        guard JSONSerialization.isValidJSONObject(command) else { return nil }
        return try? JSONSerialization.data(withJSONObject: command)
    }

    /// The framed `SET_ACTIVITY` command, ready for the socket.
    static func activityFrame(activity: DiscordActivity?, pid: Int32, nonce: String) -> Data? {
        guard let payload = activityCommand(activity: activity, pid: pid, nonce: nonce) else { return nil }
        return frame(opcode: opcodeFrame, payload: payload)
    }

    static func isReadyFrame(_ frame: Frame) -> Bool {
        guard frame.opcode == opcodeFrame,
              let object = jsonObject(frame.payload)
        else { return false }
        return (object["evt"] as? String) == "READY"
    }

    static func isErrorFrame(_ frame: Frame) -> Bool {
        guard frame.opcode == opcodeFrame,
              let object = jsonObject(frame.payload)
        else { return false }
        return (object["evt"] as? String) == "ERROR"
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func appendLittleEndian(_ value: UInt32, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private static func readLittleEndian(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let start = data.startIndex + offset
        var value: UInt32 = 0
        for index in 0 ..< 4 {
            value |= UInt32(data[start + index]) << UInt32(index * 8)
        }
        return value
    }
}

/// What Discord shows under a track.
nonisolated struct DiscordActivity: Equatable, Sendable {
    var details: String
    var state: String
    var startTimestamp: Int?
    var endTimestamp: Int?
    var largeImage: String?
}

/// Keeps one connection to Discord's desktop IPC socket and sends the desired presence. Driven
/// by `IntegrationCoordinator.poll()` on a one-second cadence; a missing or closed Discord is a
/// quiet retry, not an error.
actor DiscordPresence {
    /// The UserDefaults key holding the Discord application ID. Empty means disabled.
    nonisolated static let appIDKey = "discordAppID"

    enum Status: Equatable, Sendable {
        case disabled
        case unavailable
        case connecting
        case connected
    }

    private(set) var status: Status = .disabled

    private var socket: Int32 = -1
    private var receiveBuffer = Data()
    private var clientID = ""
    private var desiredActivity: DiscordActivity?
    private var hasSentActivity = false
    private var sentActivity: DiscordActivity?
    private var connectionReady = false
    private var lastConnectAttempt = Date.distantPast
    private var retryDelay: TimeInterval = 5
    private var unavailableLogged = false

    /// One poll tick: reconcile the configured ID, advance the socket, and send the activity if
    /// it changed or a new connection became ready. `activity == nil` clears what Discord shows.
    func tick(clientID rawClientID: String, activity: DiscordActivity?) {
        let id = rawClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, DiscordIPC.validClientID(id) else {
            if !clientID.isEmpty || status != .disabled {
                debugLog("DiscordPresence", "Disabled: no valid Discord application ID in \(Self.appIDKey)")
            }
            disable()
            return
        }

        if id != clientID {
            configure(clientID: id)
        }
        desiredActivity = activity

        if socket >= 0 {
            readAvailable()
            if socket >= 0, connectionReady {
                if !hasSentActivity || sentActivity != activity {
                    if sendActivity(activity) {
                        hasSentActivity = true
                        sentActivity = activity
                    }
                }
            }
        } else if Date().timeIntervalSince(lastConnectAttempt) >= retryDelay {
            lastConnectAttempt = Date()
            connect()
        }
    }

    /// Closes the connection and clears the presence; the next `tick` starts over.
    func stop() {
        closeSocket()
        clientID = ""
        desiredActivity = nil
        retryDelay = 5
        unavailableLogged = false
        status = .disabled
    }

    // MARK: - Connection

    private func configure(clientID: String) {
        closeSocket()
        self.clientID = clientID
        retryDelay = 5
        lastConnectAttempt = .distantPast
        unavailableLogged = false
        status = .connecting
    }

    private func disable() {
        closeSocket()
        clientID = ""
        desiredActivity = nil
        retryDelay = 5
        unavailableLogged = false
        status = .disabled
    }

    private func connect() {
        status = .connecting
        for path in Self.socketPaths() {
            guard let fd = Self.openSocket(at: path) else { continue }
            socket = fd
            receiveBuffer = Data()
            connectionReady = false
            guard let handshake = DiscordIPC.handshake(clientID: clientID) else {
                closeSocket()
                return
            }
            if send(handshake) {
                return
            }
            closeSocket()
        }

        status = .unavailable
        retryDelay = min(max(retryDelay * 2, 5), 30)
        if !unavailableLogged {
            unavailableLogged = true
            debugLog("DiscordPresence", "Discord desktop is not running (no IPC socket); checking quietly")
        }
    }

    private func lostConnection() {
        closeSocket()
        if status == .connected {
            debugLog("DiscordPresence", "Discord IPC closed; will reconnect when it is back")
        }
        status = .unavailable
        retryDelay = min(max(retryDelay * 2, 5), 30)
        lastConnectAttempt = Date()
    }

    private func closeSocket() {
        if socket >= 0 {
            Darwin.close(socket)
        }
        socket = -1
        receiveBuffer.removeAll(keepingCapacity: false)
        connectionReady = false
        hasSentActivity = false
        sentActivity = nil
    }

    // MARK: - Reading

    private func readAvailable() {
        guard socket >= 0 else { return }
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = chunk.withUnsafeMutableBytes { buffer in
                Darwin.recv(socket, buffer.baseAddress, buffer.count, 0)
            }
            if count > 0 {
                receiveBuffer.append(contentsOf: chunk[0 ..< count])
                if receiveBuffer.count > DiscordIPC.maxPayloadSize + 8 {
                    lostConnection()
                    return
                }
            } else if count == 0 {
                lostConnection()
                return
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                break
            } else if errno == EINTR {
                continue
            } else {
                lostConnection()
                return
            }
        }
        processFrames()
    }

    private func processFrames() {
        let parsed = DiscordIPC.parseFrames(from: receiveBuffer)
        receiveBuffer = parsed.remainder
        for frame in parsed.frames {
            switch frame.opcode {
            case DiscordIPC.opcodePing:
                if !send(DiscordIPC.frame(opcode: DiscordIPC.opcodePong, payload: frame.payload)) {
                    lostConnection()
                    return
                }
            case DiscordIPC.opcodeClose:
                lostConnection()
                return
            case DiscordIPC.opcodeFrame:
                if DiscordIPC.isReadyFrame(frame) {
                    connectionReady = true
                    status = .connected
                    retryDelay = 5
                    unavailableLogged = false
                } else if DiscordIPC.isErrorFrame(frame) {
                    debugLog("DiscordPresence", "Discord refused the Rich Presence connection")
                    lostConnection()
                    return
                }
            default:
                break
            }
        }
        if receiveBuffer.count > DiscordIPC.maxPayloadSize + 8 {
            lostConnection()
        }
    }

    // MARK: - Writing

    private func sendActivity(_ activity: DiscordActivity?) -> Bool {
        guard let frame = DiscordIPC.activityFrame(
            activity: activity,
            pid: Self.processID,
            nonce: UUID().uuidString,
        ) else {
            return false
        }
        return send(frame)
    }

    /// Writes all of `data`, waiting briefly when the local socket's buffer is full. A closed or
    /// broken socket closes this connection rather than raising SIGPIPE (disabled with
    /// SO_NOSIGPIPE).
    private func send(_ data: Data) -> Bool {
        guard socket >= 0 else { return false }
        let bytes = [UInt8](data)
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return 0 }
                return Darwin.send(socket, base.advanced(by: written), bytes.count - written, 0)
            }
            if count > 0 {
                written += count
                continue
            }
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                var descriptor = pollfd(fd: socket, events: Int16(POLLOUT), revents: 0)
                if poll(&descriptor, 1, 100) > 0 { continue }
            }
            lostConnection()
            return false
        }
        return true
    }

    // MARK: - POSIX socket

    private static let processID = Int32(ProcessInfo.processInfo.processIdentifier)

    /// Discord's socket paths: the per-user temporary directory first, as the macOS client uses,
    /// then `/tmp/discord-ipc-0` through `discord-ipc-9`.
    private static func socketPaths() -> [String] {
        var paths: [String] = []
        if let temporary = ProcessInfo.processInfo.environment["TMPDIR"], !temporary.isEmpty {
            let base = temporary.hasSuffix("/") ? String(temporary.dropLast()) : temporary
            for index in 0 ..< 10 {
                paths.append("\(base)/discord-ipc-\(index)")
            }
        }
        for index in 0 ..< 10 {
            let path = "/tmp/discord-ipc-\(index)"
            if !paths.contains(path) {
                paths.append(path)
            }
        }
        return paths
    }

    private static func openSocket(at path: String) -> Int32? {
        guard let address = socketAddress(for: path) else { return nil }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        // A write to a closed Discord must fail, not terminate the app with SIGPIPE.
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var mutableAddress = address
        let connected = withUnsafePointer(to: &mutableAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { addressPointer in
                Darwin.connect(fd, addressPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            Darwin.close(fd)
            return nil
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    private static func socketAddress(for path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count <= capacity else { return nil }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { destination in
                bytes.withUnsafeBufferPointer { source in
                    guard let base = source.baseAddress else { return }
                    for index in 0 ..< source.count {
                        destination[index] = base[index]
                    }
                }
            }
        }
        return address
    }
}
