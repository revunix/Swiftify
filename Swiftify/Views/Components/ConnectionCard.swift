//
//  ConnectionCard.swift
//  Swiftify
//
//  Playing On's connection card: the session's state, its details, and Reconnect
//

import SwiftUI

/// The connection to Spotify as a card: a status with a dot and how long it has held, the device
/// id and the last error, and Reconnect.
struct ConnectionCard: View {
    @Environment(PlayerModel.self) private var player
    var onReconnect: (@Sendable () async -> Void)?
    @State private var isReconnecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let connection = player.connection {
                HStack(spacing: 8) {
                    Circle()
                        .fill(connection.isConnected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)

                    Text("connection.status")
                        .font(.headline)

                    Spacer()

                    if connection.isConnected, let connectedSince = connection.connectedSince {
                        // A relative date, which keeps itself up to date.
                        Text("connection.connected_for \(Text(connectedSince, style: .relative))")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(connection.isConnected ? "connection.connected" : "connection.disconnected")
                            .foregroundStyle(.secondary)
                    }
                }

                if let deviceId = connection.deviceId {
                    detail("connection.device_id") {
                        Text(verbatim: deviceId)
                            .monospaced()
                            .textSelection(.enabled)
                    }
                }

                if let lastError = connection.lastError {
                    detail("connection.last_error") {
                        Text(verbatim: lastError)
                            .textSelection(.enabled)
                    }
                }

                if let onReconnect {
                    Divider()
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("connection.reconnect")
                            Text("connection.reconnect_hint")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("connection.reconnect") {
                            isReconnecting = true
                            Task {
                                await onReconnect()
                                isReconnecting = false
                            }
                        }
                        .disabled(isReconnecting)
                    }
                }
            } else {
                Text("connection.no_data")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 14)
    }

    private func detail(_ title: LocalizedStringKey, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            value()
                .lineLimit(1)
        }
        .font(.subheadline)
    }
}
