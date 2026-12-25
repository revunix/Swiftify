//
//  PlaybackClientToken.swift
//  Swiftify
//
//  The desktop-shaped Client-Token the PlayPlay license and DJ playlist endpoints expect.
//

import Foundation

/// Request body and response reader for the desktop client's `clienttoken.spotify.com` call.
///
/// The shape is the one rustify uses for its PlayPlay and DJ requests: the desktop client
/// version 1.3.14.3042 and Windows connectivity data, sent with the signed-in account's bearer.
nonisolated enum PlaybackClientTokenRequest {
    static let clientId = "65b708073fc0480ea92a077233ca87bd"
    static let desktopVersion = "1.3.14.3042"
    static let userAgent = "Spotify/1.3.14.3042"
    static let endpoint = URL(string: "https://clienttoken.spotify.com/v1/clienttoken")!

    static func encode(deviceId: String) -> Data {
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
            writer.string(field: 1, desktopVersion)
            writer.string(field: 2, clientId)
            writer.bytes(field: 3, connection)
        }
        return ProtobufWriter.message { writer in
            writer.varint(field: 1, 1)
            writer.bytes(field: 2, clientData)
        }
    }

    static func decodeToken(from data: Data) throws -> String {
        guard let granted = ProtobufReader.fields(in: data).last(2)?.bytes,
              let tokenBytes = ProtobufReader.fields(in: granted).last(1)?.bytes,
              let token = String(data: tokenBytes, encoding: .utf8),
              !token.isEmpty
        else {
            throw ClientTokenError.malformedResponse
        }
        return token
    }
}

/// A cached desktop Client-Token for PlayPlay and DJ. One instance because every caller that
/// asks Spotify for one against the same device id is treated as the same install.
actor PlaybackClientTokenProvider {
    static let shared = PlaybackClientTokenProvider()

    private var cached: String?

    private init() {}

    func token() async throws -> String {
        if let cached {
            return cached
        }
        let access = try await KeymasterSession.shared.accessToken()
        let deviceId = UserDefaultsDeviceIdStore().deviceId()
        var request = URLRequest(url: PlaybackClientTokenRequest.endpoint)
        request.httpMethod = "POST"
        request.httpBody = PlaybackClientTokenRequest.encode(deviceId: deviceId)
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.setValue("Win32", forHTTPHeaderField: "App-Platform")
        request.setValue(PlaybackClientTokenRequest.desktopVersion, forHTTPHeaderField: "Spotify-App-Version")
        request.setValue(PlaybackClientTokenRequest.userAgent, forHTTPHeaderField: "User-Agent")

        let session = await ProxySession.currentSession()
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ClientTokenError.requestFailed((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let token = try PlaybackClientTokenRequest.decodeToken(from: data)
        cached = token
        return token
    }

    func invalidate() {
        cached = nil
    }
}
