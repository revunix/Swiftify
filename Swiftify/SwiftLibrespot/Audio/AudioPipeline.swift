//
//  AudioPipeline.swift
//  SwiftLibrespot
//
//  Fetches, decrypts, decodes and plays the local player's tracks.
//
//  The decrypted file (Ogg Vorbis, FLAC or MP3) is decoded by Core Audio in an
//  AVAudioEngine, which handles every format Spotify serves in its own container.
//  Playback state and position events go to `LibrespotClient`.
//

import AVFoundation
import Foundation

/// Coordinates fetching, decryption, decoding and playback of a track.
actor AudioPipeline {
    typealias Quality = StreamQuality

    // MARK: - Events and state

    /// Everything the pipeline tells its owner, in the order it happened.
    nonisolated let events: AsyncStream<Event>
    private nonisolated let eventSink: AsyncStream<Event>.Continuation

    enum Event: Sendable {
        case state(AudioPlaybackState)
        /// Where the playhead is, on every tick while playing, and zero on stop.
        case position(UInt64)
        /// Sent once when a track has fully played out.
        case endOfTrack(String)
        /// The track being fetched ahead is one Spotify withholds, found out before the
        /// change of track needs it.
        case withheldAhead(String)
        case error(LibrespotError)
    }

    enum AudioPlaybackState: Sendable, Equatable {
        case idle
        case loading(trackUri: String, positionMs: UInt64, paused: Bool, durationMs: Int64)
        case playing(trackUri: String)
        case paused(trackUri: String)
        /// A local file is loading, playing or paused. Kept apart from the Spotify states so
        /// `LibrespotClient` never reports a local URI to Connect or advances a Spotify queue on it.
        case localLoading(trackUri: String, positionMs: UInt64, paused: Bool, durationMs: Int64)
        case localPlaying(trackUri: String)
        case localPaused(trackUri: String)
    }

    // MARK: - Dependencies

    private let credentials: SpotifyCredentials
    private let metadata: SpclientAPI
    private let fetcher: AudioFetcher

    // MARK: - Settings

    private var quality: Quality = .automatic

    // MARK: - Playback

    private var state = AudioPlaybackState.idle
    private var currentTrackUri: String?
    private(set) var currentDurationMs: Int64 = 0
    private var knownDurationMs: Int64 = 0
    private var loadingPositionMs: UInt64?
    private var loadGeneration = 0

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var file: AVAudioFile?
    private var tempFileURL: URL?
    private var scheduledStartFrame: AVAudioFramePosition = 0
    private var pausedFrame: AVAudioFramePosition?
    private var isPlaying = false
    private var isPaused = false
    private var endOfTrackFired = false
    private var isLocalTrack = false
    private var positionTimer: Task<Void, Never>?

    /// Gain asked for by the logical Connect volume, through librespot's log taper.
    private var outputGain: Float = 0.5

    /// The local DSP chain attached to the running music engine, and the settings it last got.
    private var effectChain: AudioEffectChain?
    private var audioEffects = AudioEffectsSettings.defaults

    // MARK: - Fetch ahead

    private struct PreparedTrack {
        let uri: String
        let name: String
        let durationMs: Int64
        let audio: DecryptedAudio
    }

    private var currentPrepared: PreparedTrack?
    private var djNarrations: [String: DJNarration] = [:]
    private var nextUri: String?
    private var preparedNext: PreparedTrack?
    private var preparingNext: String?
    private var prefetchTask: Task<Void, Never>?

    private static let prefetchAfterMs: Int64 = 10_000
    private static let prefetchLeadMs: Int64 = 30_000

    // MARK: - Initialization

    init(credentials: SpotifyCredentials, spclient _: SPClient?, deviceId: String, spclientHost: String?) {
        self.credentials = credentials
        metadata = SpclientAPI(credentials: credentials)
        fetcher = AudioFetcher(credentials: credentials, deviceId: deviceId, spclientHost: spclientHost)
        (events, eventSink) = AsyncStream.makeStream(of: Event.self)
        debugLog("AudioPipeline", "Initialized")
    }

    deinit {
        eventSink.finish()
    }

    var isStopped: Bool {
        state == .idle
    }

    func setQuality(_ quality: Quality) {
        guard self.quality != quality else { return }
        self.quality = quality
        preparedNext = nil
        currentPrepared = nil
    }

    /// Takes effect on the running music chain at once, and is reused when a track starts one.
    func setAudioEffects(_ settings: AudioEffectsSettings) {
        let sanitized = settings.sanitized()
        audioEffects = sanitized
        debugLog(
            "AudioEffects",
            "setAudioEffects chain=\(effectChain == nil ? "inactive" : "live") eq=\(sanitized.equalizerEnabled) effect=\(sanitized.effect.rawValue) limiter=\(sanitized.limiterEnabled) gains=\(sanitized.bandGains)",
        )
        effectChain?.apply(sanitized)
    }

    /// Reads the persisted settings again, for when they changed outside this pipeline.
    func reloadAudioEffects() {
        setAudioEffects(AudioEffectsSettings.load())
    }

    // MARK: - Public API

    /// Loads `uri` and plays it from `positionMs`, or holds it paused.
    func playTrack(uri: String, positionMs: UInt64 = 0, paused: Bool = false) async throws {
        loadGeneration += 1
        let generation = loadGeneration
        stopTimer()
        let prefetched = preparedNext?.uri == uri ? preparedNext : nil
        if prefetched == nil {
            cancelPrefetch()
        } else {
            prefetchTask?.cancel()
            prefetchTask = nil
            preparingNext = nil
        }
        if uri.hasPrefix("rustify:dj:") {
            cancelPrefetch()
            try await playNarration(uri: uri, paused: paused, generation: generation)
            return
        }

        debugLog("AudioPipeline", "playTrack \(uri) at \(positionMs)ms")
        let name: String
        let durationMs: Int64
        let prepared: PreparedTrack

        if let prefetched {
            name = prefetched.name
            durationMs = prefetched.durationMs
            prepared = prefetched
            self.preparedNext = nil
        } else {
            // Metadata first, so a track Spotify withholds is never announced as loading.
            let track: SpclientTrack
            do {
                guard let id = SpotifyURI.trackId(from: uri) else {
                    throw LibrespotError.trackNotFound(uri)
                }
                track = try await metadata.track(id: id)
            } catch {
                await teardownPlayback()
                throw error
            }
            name = track.name ?? uri
            guard !track.isWithheld else {
                await teardownPlayback()
                throw LibrespotError.trackUnavailable(name: name)
            }
            durationMs = Int64(track.duration ?? 0)

            guard generation == loadGeneration else { throw CancellationError() }

            knownDurationMs = durationMs
            currentDurationMs = durationMs
            loadingPositionMs = positionMs
            debugLog("AudioPipeline", "Loading \(name): \(durationMs)ms; fetching audio")
            publish(.loading(trackUri: uri, positionMs: positionMs, paused: paused, durationMs: durationMs))

            if let currentPrepared, currentPrepared.uri == uri, currentPrepared.name == name {
                prepared = currentPrepared
            } else {
                do {
                    prepared = try await prepare(uri: uri, name: name, durationMs: durationMs)
                } catch {
                    if generation == loadGeneration {
                        await teardownPlayback()
                    }
                    throw error
                }
            }
        }

        if prefetched != nil {
            knownDurationMs = durationMs
            currentDurationMs = durationMs
            loadingPositionMs = positionMs
            debugLog("AudioPipeline", "Loading \(name): \(durationMs)ms; using prefetched audio")
            publish(.loading(trackUri: uri, positionMs: positionMs, paused: paused, durationMs: durationMs))
        }

        guard generation == loadGeneration else { throw CancellationError() }
        debugLog("AudioPipeline", "Prepared \(uri), starting output")
        await teardownPlayback(keepPrepared: true)
        guard generation == loadGeneration else { throw CancellationError() }

        do {
            try startPlaying(prepared: prepared, positionMs: positionMs, paused: paused, generation: generation)
            debugLog("AudioPipeline", "Output started for \(uri)")
        } catch {
            await teardownPlayback()
            debugLog("AudioPipeline", "Starting output failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Opens `url` as a local file, stopping any Spotify track, and plays it from `positionMs`.
    /// The URL's security scope is the caller's: it must stay open for as long as this plays.
    func playLocalFile(
        url: URL,
        trackUri: String,
        durationMs: Int64,
        positionMs: UInt64 = 0,
        paused: Bool = false,
    ) async throws {
        loadGeneration += 1
        let generation = loadGeneration
        stopTimer()
        cancelPrefetch()

        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            await teardownPlayback()
            throw LibrespotError.decodingFailed(error.localizedDescription)
        }

        let computedDuration = Int64((Double(audioFile.length) / max(audioFile.processingFormat.sampleRate, 1) * 1000.0).rounded())
        let actualDuration = durationMs > 0 ? durationMs : computedDuration
        knownDurationMs = actualDuration
        currentDurationMs = actualDuration
        loadingPositionMs = positionMs
        publish(.localLoading(trackUri: trackUri, positionMs: positionMs, paused: paused, durationMs: actualDuration))

        await teardownPlayback()
        guard generation == loadGeneration else { throw CancellationError() }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let chain = AudioEffectChain(engine: engine, player: player, format: audioFile.processingFormat)
        audioEffects = AudioEffectsSettings.load()
        chain.apply(audioEffects)
        chain.installSpectrumTap()
        player.volume = outputGain
        engine.prepare()
        do {
            try engine.start()
        } catch {
            chain.removeSpectrumTap()
            throw error
        }

        self.engine = engine
        self.player = player
        self.effectChain = chain
        file = audioFile
        tempFileURL = nil
        currentPrepared = nil
        currentTrackUri = trackUri
        currentDurationMs = actualDuration
        knownDurationMs = actualDuration
        loadingPositionMs = nil
        isLocalTrack = true

        let sampleRate = audioFile.processingFormat.sampleRate
        let startFrame = min(
            max(AVAudioFramePosition((Double(positionMs) / 1000.0) * sampleRate), 0),
            max(audioFile.length - 1, 0),
        )
        scheduledStartFrame = startFrame
        pausedFrame = startFrame
        endOfTrackFired = false
        isPaused = paused
        isPlaying = !paused

        schedule(from: startFrame, generation: generation)
        if paused {
            publish(.localPaused(trackUri: trackUri))
        } else {
            player.play()
            startPositionTimer()
            publish(.localPlaying(trackUri: trackUri))
        }
    }

    /// Fetches a track at the current quality into the shared disk cache, for offline listening.
    @discardableResult
    func downloadTrack(trackUri: String, name: String) async throws -> DecryptedAudio {
        let audio = try await fetcher.fetch(trackURI: trackUri, name: name, quality: quality)
        // `fetch` skips the disk write when the audio was already in its memory cache, so write it
        // here too: a track just streamed is still downloadable.
        guard AudioDiskCache().store(audio, trackURI: trackUri, quality: quality) != nil else {
            throw LibrespotError.invalidState("Download could not be saved")
        }
        return audio
    }

    private func playNarration(uri: String, paused: Bool, generation: Int) async throws {
        guard let narration = djNarrations[uri] else {
            throw LibrespotError.trackUnavailable(name: "DJ is speaking")
        }
        guard let audio = await narration.mp3(using: credentials), !audio.isEmpty else {
            throw LibrespotError.trackUnavailable(name: "DJ is speaking")
        }
        guard generation == loadGeneration else { throw CancellationError() }

        let directory = try Self.audioDirectory()
        let url = directory.appendingPathComponent("\(UUID().uuidString).mp3")
        try audio.write(to: url, options: .atomic)
        let audioFile = try AVAudioFile(forReading: url)
        let durationMs = Int64(Double(audioFile.length) / max(audioFile.processingFormat.sampleRate, 1) * 1000.0)

        knownDurationMs = durationMs
        currentDurationMs = durationMs
        loadingPositionMs = 0
        publish(.loading(trackUri: uri, positionMs: 0, paused: paused, durationMs: durationMs))

        await teardownPlayback()
        guard generation == loadGeneration else { throw CancellationError() }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: audioFile.processingFormat)
        player.volume = outputGain
        engine.prepare()
        try engine.start()

        self.engine = engine
        self.player = player
        file = audioFile
        tempFileURL = url
        currentTrackUri = uri
        isLocalTrack = false
        loadingPositionMs = nil
        scheduledStartFrame = 0
        pausedFrame = 0
        endOfTrackFired = false
        isPaused = paused
        isPlaying = !paused
        schedule(from: 0, generation: generation)
        if paused {
            publish(.paused(trackUri: uri))
        } else {
            player.play()
            startPositionTimer()
            publish(.playing(trackUri: uri))
        }
    }

    func pause() async {
        guard let uri = currentTrackUri, isPlaying, !isPaused, let player else { return }
        pausedFrame = currentFrame()
        player.pause()
        isPaused = true
        isPlaying = false
        stopTimer()
        publishPaused(uri)
    }

    func resume() async {
        guard let uri = currentTrackUri, isPaused, let player, let engine else { return }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                eventSink.yield(.error(.decodingFailed(error.localizedDescription)))
                return
            }
        }
        pausedFrame = nil
        isPaused = false
        isPlaying = true
        player.play()
        startPositionTimer()
        publishPlaying(uri)
    }

    func stop() async {
        loadGeneration += 1
        cancelPrefetch()
        await teardownPlayback()
        loadingPositionMs = nil
        state = .idle
        eventSink.yield(.state(.idle))
    }

    func seek(positionMs: UInt64) async throws {
        guard let file, let player, let uri = currentTrackUri else {
            throw LibrespotError.invalidState("Nothing is loaded to seek")
        }
        let sampleRate = file.processingFormat.sampleRate
        let target = min(
            max(AVAudioFramePosition((Double(positionMs) / 1000.0) * sampleRate), 0),
            max(file.length - 1, 0),
        )
        let wasPaused = isPaused

        loadGeneration += 1
        let generation = loadGeneration
        player.stop()
        scheduledStartFrame = target
        pausedFrame = target
        endOfTrackFired = false
        isPaused = wasPaused
        isPlaying = !wasPaused

        schedule(from: target, generation: generation)
        if !wasPaused {
            player.play()
            startPositionTimer()
            publishPlaying(uri)
        } else {
            stopTimer()
            publishPaused(uri)
        }
        eventSink.yield(.position(frameToMs(target)))
    }

    /// Tells the pipeline what the queue will play next. A fetch already made for a track that
    /// is no longer next is dropped.
    func setNextTrack(_ uri: String?) {
        nextUri = uri
        if preparedNext?.uri != uri {
            preparedNext = nil
        }
        if preparingNext != uri {
            prefetchTask?.cancel()
            prefetchTask = nil
            preparingNext = nil
        }
    }

    /// Registers the DJ narration clips a page names, by their synthetic `rustify:dj:` uri.
    func setNarrations(_ narrations: [String: DJNarration]) {
        for (uri, narration) in narrations {
            djNarrations[uri] = narration
        }
    }

    func clearNarrations() {
        djNarrations.removeAll()
    }

    func setOutputVolume(_ volume: Double) async {
        let clamped = max(0, min(1, volume))
        if clamped <= 0 {
            outputGain = 0
        } else if clamped >= 1 {
            outputGain = 1
        } else {
            let dbRatio = 1000.0
            outputGain = Float(exp(log(dbRatio) * clamped) / dbRatio)
        }
        player?.volume = outputGain
    }

    func currentPositionMs() -> UInt64 {
        guard currentTrackUri != nil, file != nil else {
            return loadingPositionMs ?? 0
        }
        return frameToMs(currentFrame())
    }

    // MARK: - Preparing

    private func prepare(uri: String, name: String, durationMs: Int64) async throws -> PreparedTrack {
        let audio = try await fetcher.fetch(trackURI: uri, name: name, quality: quality)
        return PreparedTrack(uri: uri, name: name, durationMs: durationMs, audio: audio)
    }

    private func fetchNextIfDue(positionMs: Int64) {
        guard nextUri != nil, preparedNext == nil, preparingNext == nil, currentTrackUri != nil else { return }
        guard positionMs >= Self.prefetchAfterMs || knownDurationMs - positionMs < Self.prefetchLeadMs else { return }
        guard let next = nextUri, next != currentTrackUri, !next.hasPrefix("rustify:dj:") else { return }

        preparingNext = next
        prefetchTask = Task { [weak self] in
            guard let self else { return }
            await self.prefetch(next)
        }
    }

    private func prefetch(_ uri: String) async {
        do {
            guard let id = SpotifyURI.trackId(from: uri) else { return }
            let track = try await metadata.track(id: id)
            let name = track.name ?? uri
            if track.isWithheld {
                debugLog("AudioPipeline", "\(uri) is withheld, found out ahead")
                finishPrefetch(uri: uri, prepared: nil, withheld: true)
                return
            }
            let prepared = try await prepare(uri: uri, name: name, durationMs: Int64(track.duration ?? 0))
            guard !Task.isCancelled else { return }
            finishPrefetch(uri: uri, prepared: prepared, withheld: false)
        } catch let error as LibrespotError {
            if case .trackUnavailable = error {
                finishPrefetch(uri: uri, prepared: nil, withheld: true)
            } else {
                finishPrefetch(uri: uri, prepared: nil, withheld: false)
            }
        } catch {
            finishPrefetch(uri: uri, prepared: nil, withheld: false)
        }
    }

    private func finishPrefetch(uri: String, prepared: PreparedTrack?, withheld: Bool) {
        guard preparingNext == uri else { return }
        preparingNext = nil
        prefetchTask = nil
        guard nextUri == uri else { return }
        if withheld {
            eventSink.yield(.withheldAhead(uri))
        } else if let prepared {
            preparedNext = prepared
        }
    }

    private func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        preparingNext = nil
        preparedNext = nil
    }

    // MARK: - AVAudioEngine playback

    private func startPlaying(
        prepared: PreparedTrack,
        positionMs: UInt64,
        paused: Bool,
        generation: Int,
    ) throws {
        let directory = try Self.audioDirectory()
        let extensionName = prepared.audio.fileExtension
        let url = directory.appendingPathComponent("\(UUID().uuidString).\(extensionName)")
        try prepared.audio.data.write(to: url, options: .atomic)
        tempFileURL = url

        let audioFile = try AVAudioFile(forReading: url)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let chain = AudioEffectChain(engine: engine, player: player, format: audioFile.processingFormat)
        audioEffects = AudioEffectsSettings.load()
        chain.apply(audioEffects)
        chain.installSpectrumTap()
        player.volume = outputGain
        engine.prepare()
        do {
            try engine.start()
        } catch {
            chain.removeSpectrumTap()
            throw error
        }

        self.engine = engine
        self.player = player
        self.effectChain = chain
        file = audioFile
        currentPrepared = prepared
        currentTrackUri = prepared.uri
        currentDurationMs = prepared.durationMs
        knownDurationMs = prepared.durationMs
        loadingPositionMs = nil

        let sampleRate = audioFile.processingFormat.sampleRate
        let startFrame = min(
            max(AVAudioFramePosition((Double(positionMs) / 1000.0) * sampleRate), 0),
            max(audioFile.length - 1, 0),
        )
        scheduledStartFrame = startFrame
        pausedFrame = startFrame
        endOfTrackFired = false
        isPaused = paused
        isPlaying = !paused
        isLocalTrack = false

        schedule(from: startFrame, generation: generation)
        if paused {
            publish(.paused(trackUri: prepared.uri))
        } else {
            player.play()
            startPositionTimer()
            publish(.playing(trackUri: prepared.uri))
            fetchNextIfDue(positionMs: Int64(positionMs))
        }
    }

    private func schedule(from frame: AVAudioFramePosition, generation: Int) {
        guard let file, let player else { return }
        let remaining = AVAudioFrameCount(max(file.length - frame, 0))
        player.scheduleSegment(
            file,
            startingFrame: frame,
            frameCount: remaining,
            at: nil,
            completionCallbackType: .dataPlayedBack,
        ) { [weak self] _ in
            Task { [weak self] in
                await self?.playbackCompleted(generation: generation)
            }
        }
    }

    private func playbackCompleted(generation: Int) {
        guard generation == loadGeneration, let uri = currentTrackUri, !endOfTrackFired else { return }
        guard !isPaused else { return }
        endOfTrackFired = true
        isPlaying = false
        stopTimer()
        debugLog("AudioPipeline", "End of track \(uri)")
        eventSink.yield(.endOfTrack(uri))
    }

    /// The track frame currently audible.
    private func currentFrame() -> AVAudioFramePosition {
        if !isPlaying || isPaused {
            return pausedFrame ?? scheduledStartFrame
        }
        guard let player, let nodeTime = player.lastRenderTime, let playerTime = player.playerTime(forNodeTime: nodeTime) else {
            return pausedFrame ?? scheduledStartFrame
        }
        return scheduledStartFrame + AVAudioFramePosition(playerTime.sampleTime)
    }

    private func frameToMs(_ frame: AVAudioFramePosition) -> UInt64 {
        guard let file else { return 0 }
        let sampleRate = max(file.processingFormat.sampleRate, 1)
        let ms = Double(max(frame, 0)) / sampleRate * 1000.0
        return UInt64(max(ms, 0))
    }

    /// Tears down the running output. Keeps the prepared copy when loading the same track again.
    private func teardownPlayback(keepPrepared: Bool = false) async {
        stopTimer()
        player?.stop()
        engine?.stop()
        effectChain?.removeSpectrumTap()
        effectChain = nil
        player = nil
        engine = nil
        file = nil
        isPlaying = false
        isPaused = false
        pausedFrame = nil
        currentTrackUri = nil
        loadingPositionMs = nil
        isLocalTrack = false
        if let url = tempFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        tempFileURL = nil
        if !keepPrepared {
            currentPrepared = nil
        }
        await AudioSpectrumModel.shared.clear()
    }

    // MARK: - Position timer

    private func startPositionTimer() {
        positionTimer?.cancel()
        positionTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await self?.tick()
            }
        }
    }

    private func stopTimer() {
        positionTimer?.cancel()
        positionTimer = nil
    }

    private func tick() {
        guard currentTrackUri != nil, isPlaying, !isPaused, !endOfTrackFired else { return }
        let positionMs = frameToMs(currentFrame())
        eventSink.yield(.position(positionMs))
        fetchNextIfDue(positionMs: Int64(positionMs))
    }

    // MARK: - Publishing and helpers

    private func publish(_ newState: AudioPlaybackState) {
        state = newState
        eventSink.yield(.state(newState))
    }

    private func publishPlaying(_ uri: String) {
        publish(isLocalTrack ? .localPlaying(trackUri: uri) : .playing(trackUri: uri))
    }

    private func publishPaused(_ uri: String) {
        publish(isLocalTrack ? .localPaused(trackUri: uri) : .paused(trackUri: uri))
    }

    private static func audioDirectory() throws -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("Swiftify/Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
}
