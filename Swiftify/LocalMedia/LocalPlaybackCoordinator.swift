//
//  LocalPlaybackCoordinator.swift
//  Swiftify
//
//  Connects the local file library to the audio pipeline: resolving the chosen files with
//  security scope, handing them to `LibrespotClient`, and forwarding the transport controls
//  the now-playing bar sends while a local file plays.
//

import Foundation
import Observation

@MainActor
@Observable
final class LocalPlaybackCoordinator {
    static let shared = LocalPlaybackCoordinator()

    /// What went wrong opening the chosen files, for the view to show.
    private(set) var lastError: String?

    /// The queue the current local session plays, kept so its security scopes stay open until
    /// the session ends.
    private(set) var queue: [LocalAudioTrack] = []
    private(set) var currentIndex: Int?

    private var access: LocalFileAccessScope?

    init() {
        Task { [weak self] in
            await LibrespotClient.shared.setLocalLeaveHandler { [weak self] in
                Task { @MainActor in self?.releaseAccess() }
            }
        }
    }

    /// Whether the currently shown track is a local file.
    var isLocalPlaybackActive: Bool {
        guard let uri = PlayerModel.shared.playback?.trackUri else { return false }
        return LocalFile.isLocalURI(uri)
    }

    /// Opens `files[index]` and plays it, replacing any Spotify or earlier local playback.
    func play(files: [LocalFile], at index: Int) {
        guard !files.isEmpty else { return }
        lastError = nil

        let resolved = LocalFileLibrary.shared.playbackTracks(for: files)
        let targetIndex: Int
        if files.indices.contains(index), let mapped = resolved.indices[files[index].id] {
            targetIndex = mapped
        } else if !resolved.tracks.isEmpty {
            targetIndex = 0
        } else {
            lastError = String(localized: "local_files.error.none_playable")
            return
        }

        releaseAccess()
        access = resolved.scope
        queue = resolved.tracks
        currentIndex = targetIndex

        let tracks = resolved.tracks
        Task { [weak self] in
            do {
                try await LibrespotClient.shared.playLocal(tracks, startIndex: targetIndex)
            } catch {
                self?.playbackFailed(error)
            }
        }
    }

    /// Stops local playback and returns the player to rest.
    func stop() {
        Task { [weak self] in
            await LibrespotClient.shared.stopLocal()
            self?.releaseAccess()
        }
    }

    func togglePlayPause() {
        if PlayerModel.shared.playback?.isPlaying == true {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        Task { await LibrespotClient.shared.pauseLocal() }
    }

    func resume() {
        Task { await LibrespotClient.shared.resumeLocal() }
    }

    func seek(to positionMs: UInt32) {
        Task {
            do {
                try await LibrespotClient.shared.seekLocal(positionMs: UInt64(positionMs))
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }

    func next() {
        Task { await LibrespotClient.shared.nextLocal() }
    }

    func previous() {
        Task { await LibrespotClient.shared.previousLocal() }
    }

    private func playbackFailed(_ error: any Error) {
        releaseAccess()
        lastError = error.localizedDescription
    }

    private func releaseAccess() {
        access?.stop()
        access = nil
        queue = []
        currentIndex = nil
    }
}
