//
//  StatsProbeView.swift
//  Swiftify
//
//  A diagnostic page: the phone app's stats service, asked from this Mac with the requests that
//  app builds.
//

import SwiftUI

/// The stats RPCs the official phone app uses, asked the way it asks them.
///
/// **A test page, deliberately raw.** Each row sends the protobuf body the APK's own builder
/// constructs — a `Timestamp`, an `InclusiveInterval`, the system time zone, and `pzu`'s details
/// type — and shows what comes back, in text and in hex, because the response schema is the part
/// still unknown.
struct StatsProbeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var probe = SpotifyStatsProbe()
    @State private var identity: SpotifyStatsProbe.Identity = .desktop

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("stats.probe.title")
                    .font(.title2.bold())
                Spacer(minLength: 0)
                Button("action.done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Text("stats.probe.description")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                // Verbatim, not localized: the names are the phone app's own.
                Picker("stats.probe.identity", selection: $identity) {
                    Text(verbatim: "desktop client").tag(SpotifyStatsProbe.Identity.desktop)
                    Text(verbatim: "android client").tag(SpotifyStatsProbe.Identity.android)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)

                Button("stats.probe.run_all") {
                    Task { await probe.runAll(identity: identity) }
                }
                .disabled(probe.isRunning)

                if probe.isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let note = probe.identityNote {
                Text(note)
                    .font(.caption2)
                    .monospaced()
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(SpotifyStatsProbe.RequestKind.allCases) { kind in
                    row(kind)
                    if kind != SpotifyStatsProbe.RequestKind.allCases.last {
                        Divider()
                    }
                }
            }
            .padding(.vertical, 4)
            .background(.quaternary, in: .rect(cornerRadius: 8))
        }
        .padding(24)
        .frame(width: 600)
    }

    private func row(_ kind: SpotifyStatsProbe.RequestKind) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(verbatim: "\(kind.method) · \(kind.rawValue)")
                    .font(.callout.weight(.semibold))
                    .monospaced()

                Spacer(minLength: 0)

                if probe.running.contains(kind.rawValue) {
                    ProgressView()
                        .controlSize(.mini)
                }

                Button("stats.probe.run") {
                    Task { await probe.run(kind, identity: identity) }
                }
                .controlSize(.small)
                .disabled(probe.running.contains(kind.rawValue))
            }

            if let result = probe.results[kind.rawValue] {
                if let failure = result.failure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text(statusLine(result))
                        .font(.caption)
                        .monospaced()
                        .foregroundStyle(result.grpc?.code == 0 ? .green : .secondary)
                }

                if let text = result.text {
                    Text(text)
                        .font(.caption)
                        .monospaced()
                        .textSelection(.enabled)
                        .lineLimit(3)
                }

                if result.byteCount > 0 {
                    Text("stats.probe.bytes \(result.byteCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(result.hexPreview)
                        .font(.caption2)
                        .monospaced()
                        .textSelection(.enabled)
                        .lineLimit(3)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func statusLine(_ result: StatsProbeResult) -> String {
        guard let grpc = result.grpc else {
            return "HTTP \(result.httpStatus)"
        }
        let message = grpc.message.flatMap { $0.isEmpty ? nil : " — \($0)" } ?? ""
        return "HTTP \(result.httpStatus) · \(grpc.code) \(grpc.name)\(message)"
    }
}
