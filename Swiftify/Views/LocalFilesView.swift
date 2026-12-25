//
//  LocalFilesView.swift
//  Swiftify
//
//  The Local Files and Offline page: audio files the user chose, and the decrypted tracks the
//  offline download cache holds. Presented as a sheet from the sidebar's Library section.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LocalFilesView: View {
    @Environment(\.appAccent) private var accent
    @Environment(AppStore.self) private var store

    @State private var errorMessage: String?
    @State private var isDropTargeted = false
    @State private var showClearConfirmation = false

    private var library: LocalFileLibrary { LocalFileLibrary.shared }
    private var offline: OfflineDownloads { OfflineDownloads.shared }
    private var playback: PlaybackState? { PlayerModel.shared.playback }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    localFilesSection
                    offlineSection
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 460, idealHeight: 580)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            addFiles(urls.filter { $0.isFileURL && LocalFile.supports($0) })
            return true
        } isTargeted: { isDropTargeted = $0 }
        .onAppear { offline.refresh() }
        .confirmationDialog(
            "offline.clear_confirm_title",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible,
        ) {
            Button("offline.clear_all", role: .destructive) {
                offline.clearAll()
            }
            Button("offline.cancel", role: .cancel) {}
        } message: {
            Text("offline.clear_confirm_message")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("local_files.title")
                    .font(.title2.weight(.semibold))
                Text("local_files.subtitle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button {
                presentOpenPanel()
            } label: {
                Label("local_files.add", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .help("local_files.add")
        }
    }

    // MARK: - Local Files

    private var localFilesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "local_files.section",
                detail: String(localized: "local_files.count \(library.files.count)"),
                trailing: nil,
            )

            if library.files.isEmpty {
                emptyState(
                    icon: "folder",
                    title: "local_files.empty",
                    detail: "local_files.empty_detail",
                )
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(library.files.enumerated()), id: \.element.id) { index, file in
                        localFileRow(file, index: index)
                    }
                }
                .padding(10)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func localFileRow(_ file: LocalFile, index: Int) -> some View {
        let isCurrent = playback?.trackUri == file.uri
        let isPlaying = isCurrent && playback?.isPlaying == true

        return HStack(spacing: 8) {
            Button {
                LocalPlaybackCoordinator.shared.play(files: library.files, at: index)
            } label: {
                HStack(spacing: 12) {
                    localArtwork(file, size: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isCurrent ? accent : .primary)
                            .lineLimit(1)
                        Text(verbatim: subtitle(for: file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if isCurrent {
                        Image(systemName: isPlaying ? "waveform" : "pause.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                            .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                    }

                    Text(verbatim: formatTrackTime(milliseconds: Int(file.durationMs)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("local_files.play")

            Button {
                library.remove(file)
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("local_files.remove")
        }
    }

    private func subtitle(for file: LocalFile) -> String {
        let artist = file.artist.isEmpty ? String(localized: "local_files.unknown_artist") : file.artist
        let album = file.album.isEmpty ? String(localized: "local_files.unknown_album") : file.album
        return "\(artist) — \(album)"
    }

    private func localArtwork(_ file: LocalFile, size: CGFloat) -> some View {
        Group {
            if let data = file.artworkData, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 7, style: .continuous))
    }

    // MARK: - Offline Cache

    private var offlineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "offline.title",
                detail: String(localized: "offline.summary \(offline.entries.count) \(OfflineDownloads.formattedSize(offline.totalBytes))"),
                trailing: AnyView(offlineControls),
            )

            if offline.entries.isEmpty {
                emptyState(
                    icon: "arrow.down.circle",
                    title: "offline.empty",
                    detail: "offline.empty_detail",
                )
            } else {
                VStack(spacing: 4) {
                    ForEach(offline.entries) { entry in
                        offlineRow(entry)
                    }
                }
                .padding(10)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var offlineControls: some View {
        HStack(spacing: 6) {
            Button {
                offline.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("offline.refresh")
            .accessibilityLabel("offline.refresh")

            Button(role: .destructive) {
                showClearConfirmation = true
            } label: {
                Label("offline.clear_all", systemImage: "trash")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderless)
            .disabled(offline.entries.isEmpty)
            .help("offline.clear_all")
        }
        .font(.caption)
    }

    private func offlineRow(_ entry: OfflineCacheEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: offlineTitle(for: entry))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(verbatim: "\(entry.formatLabel) · \(OfflineDownloads.formattedSize(entry.fileSize))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                offline.remove(entry)
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("offline.remove")
            .accessibilityLabel("offline.remove")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func offlineTitle(for entry: OfflineCacheEntry) -> String {
        if let id = SpotifyURI.trackId(from: entry.trackURI), let track = store.tracks[id] {
            return track.name
        }
        return entry.trackURI
    }

    // MARK: - Shared pieces

    private func sectionHeader(title: LocalizedStringKey, detail: String, trailing: AnyView?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            Text(verbatim: detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let trailing {
                trailing
            }
        }
    }

    private func emptyState(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Actions

    private func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LocalFile.supportedContentTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = String(localized: "local_files.add")
        panel.message = String(localized: "local_files.panel_message")
        guard panel.runModal() == .OK else { return }
        addFiles(panel.urls)
    }

    private func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        errorMessage = nil
        Task {
            do {
                try await library.add(urls: urls)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
