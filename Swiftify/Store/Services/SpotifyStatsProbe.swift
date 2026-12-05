//
//  SpotifyStatsProbe.swift
//  Swiftify
//
//  The stats service the official phone app calls, asked with the requests that app builds.
//

import Foundation

/// A gRPC status by number, with the name of the handful a probe can meet.
nonisolated struct GRPCStatus: Equatable, Sendable {
    let code: Int
    let message: String?

    var name: String {
        switch code {
        case 0: "OK"
        case 1: "CANCELLED"
        case 2: "UNKNOWN"
        case 3: "INVALID_ARGUMENT"
        case 4: "DEADLINE_EXCEEDED"
        case 5: "NOT_FOUND"
        case 6: "ALREADY_EXISTS"
        case 7: "PERMISSION_DENIED"
        case 8: "RESOURCE_EXHAUSTED"
        case 9: "FAILED_PRECONDITION"
        case 10: "ABORTED"
        case 11: "OUT_OF_RANGE"
        case 12: "UNIMPLEMENTED"
        case 13: "INTERNAL"
        case 14: "UNAVAILABLE"
        case 15: "DATA_LOSS"
        case 16: "UNAUTHENTICATED"
        default: "UNKNOWN(\(code))"
        }
    }
}

// MARK: - Protobuf, written by hand

/// A protobuf varint, the encoding every integer field uses.
nonisolated func protobufVarint(_ value: UInt64) -> Data {
    var data = Data()
    var rest = value
    repeat {
        var byte = UInt8(rest & 0x7F)
        rest >>= 7
        if rest != 0 { byte |= 0x80 }
        data.append(byte)
    } while rest != 0
    return data
}

/// One varint field, tag first.
nonisolated func protobufField(_ number: Int, varint value: UInt64) -> Data {
    protobufVarint(UInt64(number << 3)) + protobufVarint(value)
}

/// One length-delimited field — a string or a nested message — tag first.
nonisolated func protobufBytes(_ number: Int, _ bytes: Data) -> Data {
    protobufVarint(UInt64(number << 3 | 2)) + protobufVarint(UInt64(bytes.count)) + bytes
}

/// `google.protobuf.Timestamp` as the app builds it: seconds alone, no nanos.
nonisolated func protobufTimestamp(seconds: Int64) -> Data {
    protobufField(1, varint: UInt64(bitPattern: seconds))
}

/// `com.spotify.highlightsstats.InclusiveInterval`: a start and an end time.
nonisolated func protobufInterval(start: Int64, end: Int64) -> Data {
    protobufBytes(1, protobufTimestamp(seconds: start)) + protobufBytes(2, protobufTimestamp(seconds: end))
}

/// What one probe returned.
nonisolated struct StatsProbeResult: Equatable, Sendable {
    let httpStatus: Int
    let grpc: GRPCStatus?
    /// What came back, in bytes; a status like 16 answers with none.
    let byteCount: Int
    /// The body as text where it is text — a refusal comes back as JSON whose `code` and
    /// `message` are the interesting part.
    let text: String?
    /// The first bytes in hex, for a body whose schema is not known yet.
    let hexPreview: String
    let failure: String?
}

// MARK: - The probe

/// Asks the phone app's stats service the way the phone app asks it.
///
/// **The request shape is read out of the APK, not guessed.** `p.ib80` is a Retrofit interface
/// whose four methods post protobuf with `content-type: application/x-protobuf` to
/// `https://spclient.wg.spotify.com/spotify.highlightsandstatsview.v2.HighlightsAndStatsViewService/…`;
/// `p.sgm1` fills them through `p.fzs1`: the interval is two `google.protobuf.Timestamp`s of epoch
/// seconds, the time zone is `ZoneId.systemDefault()`, and the details type is the `pzu` enum.
///
/// The earlier attempts — a gRPC frame, then proto-JSON — answered `Expected a value.` and then
/// `PERMISSION_DENIED … product: premium`, which is why this is written the app's way.
@MainActor
@Observable
final class SpotifyStatsProbe {
    /// The requests the phone app makes, with the bodies it builds.
    nonisolated enum RequestKind: String, CaseIterable, Identifiable {
        case summary
        case summaryInterval
        case detailsTracks
        case detailsArtists
        case detailsMinutes
        case highlights

        var id: String { rawValue }

        /// The RPC this body belongs to.
        var method: String {
            switch self {
            case .summary: "Summary"
            case .summaryInterval: "SummaryInterval"
            case .detailsTracks, .detailsArtists, .detailsMinutes: "StatsDetailsInterval"
            case .highlights: "HighlightsList"
            }
        }

        /// `pzu`'s numbers, as `p.sgm1` maps its own int onto them.
        private var detailsType: UInt64? {
            switch self {
            case .detailsMinutes: 1
            case .detailsTracks: 2
            case .detailsArtists: 3
            default: nil
            }
        }

        /// The interval the phone's page opens on: the last week.
        func body(now: Date = Date(), timeZone: String = TimeZone.current.identifier) -> Data {
            let end = Int64(now.timeIntervalSince1970)
            let start = end - 7 * 24 * 60 * 60
            let zone = Data(timeZone.utf8)

            switch self {
            case .summary, .highlights:
                // SummaryRequest / HighlightsListRequest: { 1: timestamp, 2: time_zone }.
                return protobufBytes(1, protobufTimestamp(seconds: end)) + protobufBytes(2, zone)

            case .summaryInterval:
                // SummaryIntervalRequest: { 1: interval, 2: time_zone }.
                return protobufBytes(1, protobufInterval(start: start, end: end)) + protobufBytes(2, zone)

            case .detailsTracks, .detailsArtists, .detailsMinutes:
                // StatsDetailsIntervalRequest: { 1: interval, 2: time_zone, 3: details_type }.
                var body = protobufBytes(1, protobufInterval(start: start, end: end)) + protobufBytes(2, zone)
                if let detailsType {
                    body += protobufField(3, varint: detailsType)
                }
                return body
            }
        }
    }

    /// Which client the probe presents itself as.
    ///
    /// **The service authorises per client, not per account**: with the desktop client's identity
    /// it answers `PERMISSION_DENIED … product: premium` to an account that has Premium.
    nonisolated enum Identity: String, CaseIterable, Identifiable {
        case desktop
        case android

        var id: String { rawValue }
    }

    private static let service = "https://spclient.wg.spotify.com/spotify.highlightsandstatsview.v2.HighlightsAndStatsViewService"

    /// The Android client id Spotify recognises (`librespot`'s), then the ones the APK carries
    /// and the token service refuses — kept so the refusal stays visible rather than assumed.
    private static let androidClientIDs = [
        "9a8d2f0ce77a4e248bb71fefcb557637",
        "e57a3dcbd5174b20a9bfa81db99ec7d2",
        "e11b1a8713164f739d2a9d9fed5a4c01",
        "212b005bde914f2c97ab6f310c28ad98",
    ]

    private(set) var results: [String: StatsProbeResult] = [:]
    private(set) var running: Set<String> = []
    /// What the identity switch found, shown under the picker.
    private(set) var identityNote: String?
    private var mobileTokens: [String: String] = [:]

    var isRunning: Bool { !running.isEmpty }

    func run(_ kind: RequestKind, identity: Identity = .desktop) async {
        // Keyed by the kind, not the RPC: three kinds share `StatsDetailsInterval`, and each is a
        // request of its own.
        let key = kind.rawValue
        guard running.insert(key).inserted else { return }
        defer { running.remove(key) }
        results[key] = nil

        var request = URLRequest(url: URL(string: "\(Self.service)/\(kind.method)")!)
        request.httpMethod = "POST"
        request.httpBody = kind.body()
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")

        do {
            var signed = try await SpotifyCredentials.live.signed(request)
            if identity == .android, let token = await mobileClientToken() {
                signed.setValue(token, forHTTPHeaderField: "Client-Token")
                signed.setValue("ANDROID_ARM64", forHTTPHeaderField: "App-Platform")
                signed.setValue("Spotify/9.2.4.2659 Android", forHTTPHeaderField: "User-Agent")
            }
            let (data, response) = try await URLSession.shared.data(for: signed)
            let http = response as? HTTPURLResponse
            let code = http?.value(forHTTPHeaderField: "grpc-status").flatMap(Int.init)

            results[key] = StatsProbeResult(
                httpStatus: http?.statusCode ?? 0,
                grpc: code.map { GRPCStatus(code: $0, message: http?.value(forHTTPHeaderField: "grpc-message")) },
                byteCount: data.count,
                text: String(decoding: data, as: UTF8.self).nilIfEmpty,
                hexPreview: data.prefix(256).map { String(format: "%02x", $0) }.joined(separator: " "),
                failure: nil,
            )
        } catch {
            results[key] = StatsProbeResult(
                httpStatus: 0,
                grpc: nil,
                byteCount: 0,
                text: nil,
                hexPreview: "",
                failure: error.localizedDescription,
            )
        }
    }

    func runAll(identity: Identity = .desktop) async {
        for kind in RequestKind.allCases {
            await run(kind, identity: identity)
        }
    }

    /// A client token minted under a phone app client id, or nil when Spotify grants none of
    /// them. Kept apart from `ClientTokenProvider`'s cached desktop token on purpose: a probe must
    /// not leave the app's own requests carrying a token it was not minted for.
    private func mobileClientToken() async -> String? {
        let deviceId = UserDefaultsDeviceIdStore().deviceId()

        for id in Self.androidClientIDs {
            if let cached = mobileTokens[id] {
                identityNote = "android \(id)"
                return cached
            }

            var request = URLRequest(url: ClientTokenRequest.endpoint)
            request.httpMethod = "POST"
            request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            request.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
            request.httpBody = ClientTokenRequest.encode(clientId: id, deviceId: deviceId)

            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200
            else { continue }

            do {
                let granted = try ClientTokenRequest.decode(data)
                mobileTokens[id] = granted.token
                identityNote = "android \(id)"
                return granted.token
            } catch ClientTokenError.challenged {
                // Recognised as the Android client, but it wants a proof-of-work answer before
                // granting: the wall the identity experiment ran into.
                identityNote = "android \(id) — challenged (proof of work)"
                continue
            } catch {
                continue
            }
        }

        identityNote = "no client token for the android ids"
        return nil
    }
}

private extension String {
    /// An empty answer is no text, not an empty line.
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
