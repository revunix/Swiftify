//
//  PlayEventSender.swift
//  Swiftify
//
//  Reports completed Spotify plays to Spotify's own history/stats services, as rustify's
//  connect/event_sender.rs does: gabo stream events, listening presence and resume-point.
//

import CryptoKit
import Foundation

/// One completed play, with the window in which it was heard.
nonisolated struct PlayReport: Equatable, Sendable {
    let trackURI: String
    let contextURI: String
    let contextIndex: UInt32
    let shuffle: Bool
    let startMs: UInt64
    let endMs: UInt64
    let durationMs: UInt64
}

/// The protobuf bodies Spotify's history/stats receivers take. Kept as pure functions so the
/// wire shape can be pinned in tests without the network.
nonisolated enum PlayEventWire {
    static let eventsURL = URL(string: "https://spclient.wg.spotify.com/gabo-receiver-service/v3/events/")!
    static let presenceURLBase = "https://spclient.wg.spotify.com/presence2/publish/user/"
    static let resumeURL = URL(string: "https://spclient.wg.spotify.com/herodotus/spotify.resumption.v1.ResumePointRevisionService/CreateResumePointRevision")!
    static let desktopVersion = "1.3.14.3042"

    private static let clientID = Data([
        0x65, 0xb7, 0x08, 0x07, 0x3f, 0xc0, 0x48, 0x0e,
        0xa9, 0x2a, 0x07, 0x72, 0x33, 0xca, 0x87, 0xbd,
    ])
    private static let appID = Data([
        0x4c, 0x26, 0x9c, 0xe7, 0xad, 0xd4, 0x77, 0x76,
        0xa4, 0x1a, 0xf1, 0x4c, 0xf6, 0x8d, 0x9c, 0xac,
    ])

    static func reportable(_ uri: String) -> Bool {
        uri.hasPrefix("spotify:track:") || uri.hasPrefix("spotify:episode:")
    }

    /// Rustify sends a play after 30 seconds, or once half the track has played.
    static func shouldReport(listenedMs: UInt64, durationMs: UInt64) -> Bool {
        listenedMs >= 30_000 || (durationMs > 0 && listenedMs.multipliedReportingOverflow(by: 2).partialValue >= durationMs)
    }

    static func resumeBody(_ report: PlayReport) -> Data {
        ProtobufWriter.message { body in
            body.string(field: 2, "spotify:list:play-history:v1")
            body.message(field: 4) { revision in
                revision.message(field: 2) { snapshot in
                    snapshot.string(field: 6, report.trackURI)
                }
                revision.message(field: 3) { created in
                    created.varint(field: 1, report.endMs / 1000)
                    created.varint(field: 2, (report.endMs % 1000) * 1_000_000)
                }
            }
        }
    }

    static func presenceBody(_ report: PlayReport) -> Data {
        ProtobufWriter.message { state in
            state.message(field: 6) { track in
                track.string(field: 1, report.trackURI)
                track.string(field: 2, report.contextURI)
                track.varint(field: 5, report.contextIndex)
            }
        }
    }

    static func eventsBody(
        _ report: PlayReport,
        install: Data,
        sequenceID: Data,
        seq1: UInt64,
        seq2: UInt64,
        deviceName: String,
        platform: String = "macos",
    ) -> Data {
        let playbackID = uuidBytes()
        let streamID = uuidBytes()
        let traceID = uuidBytes()
        let segment = eventBody(
            "RawCoreStreamSegment",
            coreData(report, deviceID: deviceName, playbackID: playbackID, streamID: streamID, traceID: traceID),
            endMs: report.endMs,
            install: install,
            sequenceID: sequenceID,
            sequence: seq1,
            deviceName: deviceName,
            platform: platform,
        )
        let stream = eventBody(
            "RawCoreStream",
            streamData(report, deviceID: deviceName, playbackID: playbackID, streamID: streamID, traceID: traceID),
            endMs: report.endMs,
            install: install,
            sequenceID: sequenceID,
            sequence: seq2,
            deviceName: deviceName,
            platform: platform,
        )
        return ProtobufWriter.message { body in
            body.bytes(field: 1, segment)
            body.bytes(field: 1, stream)
        }
    }

    private static func eventBody(
        _ name: String,
        _ data: Data,
        endMs: UInt64,
        install: Data,
        sequenceID: Data,
        sequence: UInt64,
        deviceName: String,
        platform: String,
    ) -> Data {
        ProtobufWriter.message { env in
            env.string(field: 2, name)
            context(&env, "message", data)
            context(&env, "context_client_id", ProtobufWriter.message { $0.bytes(field: 1, clientID) })
            context(&env, "context_installation_id", ProtobufWriter.message { $0.bytes(field: 1, install) })
            context(&env, "context_application_desktop", appDesktop())
            context(&env, "context_device_desktop", deviceDesktop(deviceName: deviceName, platform: platform))
            context(&env, "context_monotonic_clock", ProtobufWriter.message {
                $0.varint(field: 1, 312)
                $0.varint(field: 2, 470_130_752)
            })
            context(&env, "context_sdk", ProtobufWriter.message {
                $0.string(
                    field: 1,
                    "0.9.4-rl-essopt-loginsend-onlinesend-bcdsend-heartbeat300.0s/30.0s-modern-payload125kB-batch100",
                )
                $0.string(field: 2, "cpp")
            })
            context(&env, "context_client_context_id", Data())
            context(&env, "context_time", ProtobufWriter.message { $0.varint(field: 1, endMs) })
            env.bytes(field: 4, sequenceID)
            env.varint(field: 5, sequence)
        }
    }

    private static func context(_ writer: inout ProtobufWriter, _ name: String, _ data: Data) {
        writer.message(field: 3) { field in
            field.string(field: 1, name)
            field.bytes(field: 2, data)
        }
    }

    private static func appDesktop() -> Data {
        ProtobufWriter.message { app in
            app.string(field: 1, desktopVersion)
            app.varint(field: 2, 0)
            app.bytes(field: 3, appID)
        }
    }

    private static func deviceDesktop(deviceName: String, platform: String) -> Data {
        ProtobufWriter.message { device in
            device.string(field: 1, platform)
            device.string(field: 2, deviceName)
            device.string(field: 3, "PC")
            device.string(field: 4, "")
            device.string(field: 5, "")
        }
    }

    private static func coreData(
        _ report: PlayReport,
        deviceID: String,
        playbackID: Data,
        streamID: Data,
        traceID: Data,
    ) -> Data {
        let duration = max(report.durationMs, 1)
        let start = report.startMs
        let end = report.endMs
        return ProtobufWriter.message { d in
            d.bytes(field: 1, playbackID)
            d.varint(field: 2, 0)
            d.varint(field: 3, duration)
            d.varint(field: 4, duration)
            d.string(field: 5, "fwdbtn")
            d.string(field: 6, "fwdbtn")
            d.double(field: 7, 1.0)
            d.varint(field: 8, start)
            d.varint(field: 9, end)
            d.varint(field: 10, 0)
            d.varint(field: 11, 0)
            d.varint(field: 12, 0)
            d.string(field: 13, "audio")
            d.varint(field: 14, 6_007_200_000_000_000)
            d.string(field: 15, report.trackURI)
            d.varint(field: 16, 470_107_845)
            d.varint(field: 17, 470_130_752)
            d.varint(field: 18, 1)
            d.string(field: 19, "context")
            d.string(field: 20, "boombox")
            d.string(field: 21, "")
            d.bytes(field: 22, streamID)
            d.string(field: 23, "")
            d.string(field: 24, "")
            d.string(field: 25, report.contextURI)
            d.varint(field: 26, start)
            d.varint(field: 27, end)
            d.varint(field: 28, 0)
            d.varint(field: 30, 0)
            d.string(field: 31, "unknown")
            d.varint(field: 33, duration)
            d.varint(field: 34, duration)
            d.varint(field: 36, 0)
            d.bytes(field: 38, traceID)
            d.string(field: 39, "list-player")
            d.string(field: 40, report.contextURI)
            d.string(field: 43, "speaker")
            d.string(field: 44, "unknown")
            for field in [45, 46, 47, 48, 50, 51, 54] {
                d.varint(field: field, 0)
            }
            d.string(field: 56, "Vorbis 160 kbps")
            d.string(field: 58, "none")
            d.string(field: 59, "app_integration")
            d.string(field: 62, "partner_api_client")
            d.string(field: 63, "partner_api_client")
            d.string(field: 64, "5KxtNaVMeuins1PBBJ1Xmo")
            d.string(field: 65, "ssp~06632f296dfe70e75f1dc056df71039fa71f")
            d.string(field: 66, "")
            d.string(field: 67, "")
            d.varint(field: 70, 1)
            d.varint(field: 71, 0)
            d.varint(field: 72, 1)
            d.varint(field: 73, start)
            for field in [74, 76, 77, 78] {
                d.varint(field: field, 0)
            }
            d.string(field: 79, "spotify")
            d.string(field: 80, "PC desktop")
            d.string(field: 81, "computer")
            d.string(field: 82, "")
            d.string(field: 84, "local")
            d.string(field: 87, "fwdbtn")
            d.string(field: 88, deviceID)
        }
    }

    private static func streamData(
        _ report: PlayReport,
        deviceID: String,
        playbackID: Data,
        streamID: Data,
        traceID: Data,
    ) -> Data {
        let duration = max(report.durationMs, 1)
        let start = report.startMs
        let end = report.endMs
        return ProtobufWriter.message { d in
            d.bytes(field: 1, playbackID)
            d.string(field: 2, "")
            d.string(field: 3, "")
            d.string(field: 4, "")
            d.string(field: 5, "audio")
            d.string(field: 9, "partner_api_client")
            d.string(field: 10, "fwdbtn")
            d.string(field: 11, "partner_api_client")
            d.string(field: 12, "fwdbtn")
            d.varint(field: 13, start)
            d.varint(field: 14, duration)
            d.varint(field: 15, duration)
            for field in [16, 17, 19, 20] {
                d.varint(field: field, 0)
            }
            d.varint(field: 21, report.shuffle ? 1 : 0)
            d.string(field: 22, "Vorbis 160 kbps")
            d.string(field: 23, report.contextURI)
            d.string(field: 24, report.trackURI)
            d.string(field: 25, "")
            d.varint(field: 26, 0)
            d.varint(field: 27, 0)
            d.string(field: 28, "context")
            d.string(field: 29, "app_integration")
            d.string(field: 32, "none")
            d.string(field: 34, "")
            d.string(field: 35, "")
            d.varint(field: 37, 6_007_200_000_000_000)
            d.string(field: 38, "full")
            d.varint(field: 39, 1)
            d.varint(field: 40, 0)
            d.varint(field: 42, 0)
            d.varint(field: 43, 0)
            d.string(field: 44, "local")
            d.string(field: 45, "boombox")
            d.varint(field: 46, 0)
            d.string(field: 47, "")
            d.string(field: 48, "ssp~06632f296dfe70e75f1dc056df71039fa71f")
            d.string(field: 49, "")
            d.string(field: 52, "")
            d.bytes(field: 53, streamID)
            d.varint(field: 54, 0)
            d.varint(field: 55, 1)
            d.varint(field: 56, end)
            d.varint(field: 57, 0)
            d.string(field: 59, "5KxtNaVMeuins1PBBJ1Xmo")
            d.string(field: 61, "")
            d.string(field: 64, "")
            d.varint(field: 67, 0)
            d.string(field: 69, "boombox")
            d.bytes(field: 70, traceID)
            d.string(field: 71, "list-player")
            d.string(field: 75, "speaker")
            d.string(field: 76, "unknown")
            d.string(field: 77, report.contextURI)
            d.string(field: 78, "spotify")
            d.string(field: 79, "PC desktop")
            d.string(field: 80, "computer")
            d.string(field: 82, deviceID)
        }
    }

    private static func uuidBytes() -> Data {
        var uuid = UUID().uuid
        return withUnsafeBytes(of: &uuid) { Data($0) }
    }
}

/// Sends completed plays and keeps the installation ID/sequence across launches, as Rustify's
/// `Sender` does. Network failures are ignored: reporting is best effort and must never affect
/// playback.
actor PlayEventSender {
    static let shared = PlayEventSender()

    private static let installationKey = "swiftify.playEventInstallationID"
    private static let sequenceKey = "swiftify.playEventSequence"

    private let credentials: SpotifyCredentials
    private let deviceId: String
    private var installationID: Data
    private var sequence: UInt64

    init(credentials: SpotifyCredentials = .live, deviceId: String = "Swiftify", defaults: UserDefaults = .standard) {
        self.credentials = credentials
        self.deviceId = deviceId
        if let saved = defaults.string(forKey: Self.installationKey),
           let data = decodeHex(saved), data.count == 16
        {
            installationID = data
        } else {
            var uuid = UUID().uuid
            let generated = withUnsafeBytes(of: &uuid) { Data($0) }
            installationID = generated
            defaults.set(generated.hexString, forKey: Self.installationKey)
        }
        let savedSequence = defaults.object(forKey: Self.sequenceKey) as? NSNumber
        sequence = max(savedSequence?.uint64Value ?? 1, 1)
    }

    func report(_ report: PlayReport, username: String, deviceName: String = "Swiftify") async {
        guard !username.isEmpty else { return }
        guard PlayEventWire.reportable(report.trackURI) else { return }
        let seq1 = sequence
        let seq2 = seq1 &+ 1
        sequence = seq2 &+ 1
        UserDefaults.standard.set(sequence, forKey: Self.sequenceKey)

        var sequenceInput = installationID
        sequenceInput.append(0x5f)
        sequenceInput.append(contentsOf: Data(username.utf8))
        let sequenceID = Data(Insecure.SHA1.hash(data: sequenceInput))

        let events = PlayEventWire.eventsBody(
            report,
            install: installationID,
            sequenceID: sequenceID,
            seq1: seq1,
            seq2: seq2,
            deviceName: deviceName,
        )
        let presence = PlayEventWire.presenceBody(report)
        let resume = PlayEventWire.resumeBody(report)

        do {
            let access = try await credentials.accessToken()
            var eventsRequest = URLRequest(url: PlayEventWire.eventsURL)
            eventsRequest.httpMethod = "POST"
            eventsRequest.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
            eventsRequest.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            eventsRequest.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
            eventsRequest.httpBody = events

            var presenceRequest = URLRequest(url: URL(string: PlayEventWire.presenceURLBase + username)!)
            presenceRequest.httpMethod = "PUT"
            presenceRequest.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
            presenceRequest.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            presenceRequest.httpBody = presence

            var resumeRequest = URLRequest(url: PlayEventWire.resumeURL)
            resumeRequest.httpMethod = "POST"
            resumeRequest.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
            resumeRequest.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            resumeRequest.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
            resumeRequest.httpBody = resume

            async let eventsResult = try? await credentials.transport(eventsRequest)
            async let presenceResult = try? await credentials.transport(presenceRequest)
            async let resumeResult = try? await credentials.transport(resumeRequest)
            let responses = await (eventsResult, presenceResult, resumeResult)
            for response in [responses.0, responses.1, responses.2] {
                if let http = response?.1 as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
                    debugLog("PlayEventSender", "Event delivery failed: HTTP \(http.statusCode)")
                }
            }
        } catch {
            debugLog("PlayEventSender", "Could not report play: \(error.localizedDescription)")
        }
    }
}

private nonisolated func decodeHex(_ string: String) -> Data? {
    guard string.count.isMultiple(of: 2) else { return nil }
    var bytes = [UInt8]()
    bytes.reserveCapacity(string.count / 2)
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        guard let byte = UInt8(string[index ..< next], radix: 16) else { return nil }
        bytes.append(byte)
        index = next
    }
    return Data(bytes)
}
