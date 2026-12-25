//
//  NowPlayingBarView.swift
//  Swiftify
//
//  Persistent now playing bar at the bottom of the window
//

import AppKit
import SwiftUI

struct NowPlayingBarView: View {
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(TrackService.self) private var trackService
    @Environment(\.displayScale) private var displayScale
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(PlayerModel.self) private var player
    @Environment(WindowState.self) private var windowState
    @Environment(DeviceService.self) private var deviceService

    @State private var cachedAlbumArtImage: Image?
    private let network = NetworkMonitor.shared
    @State private var cachedAlbumArtURL: String?
    /// What the bar's own width leaves room for. A tier rather than the width, so a resize
    /// redraws the bar only when it crosses one.
    @State private var fit = Fit.everything

    @State private var showFullErrorMessage = false
    @State private var showDevices = false
    @State private var showNewPlaylistDialog = false
    @State private var showPlaylistPicker = false
    @State private var showDJPanel = false
    @State private var trackAttributes = TrackAttributesService()

    /// Whether something is currently playing or queued
    private var hasPlayback: Bool {
        playbackViewModel.currentTrackUri != nil
    }

    /// The local file the bar shows, when a local file plays instead of a Spotify track.
    private var localTrack: LocalFile? {
        guard let uri = playbackViewModel.currentTrackUri ?? player.playback?.trackUri,
              let id = LocalFile.id(from: uri)
        else { return nil }
        return LocalFileLibrary.shared.files.first { $0.id == id }
    }

    private var isLocalPlayback: Bool {
        LocalFile.isLocalURI(playbackViewModel.currentTrackUri ?? player.playback?.trackUri ?? "")
    }

    private var localPlayback: LocalPlaybackCoordinator {
        LocalPlaybackCoordinator.shared
    }

    static let maxBarWidth: CGFloat = 720
    private static let barHeight: CGFloat = 60
    private static let barBottomPadding: CGFloat = 12

    /// Under 640 pt the time gives way and the title keeps the room.
    private nonisolated enum Fit: Equatable {
        case everything
        case noTime

        init(width: CGFloat) {
            self = width >= 640 ? .everything : .noTime
        }
    }

    /// The room a scrolling page leaves under its end, which the bar floats over, with 20 to spare.
    static let contentClearance = barHeight + barBottomPadding + 20

    var body: some View {
        playerLayout
            .frame(height: Self.barHeight)
            .frame(maxWidth: Self.maxBarWidth)
            .onGeometryChange(for: Fit.self) { Fit(width: $0.size.width) } action: { fit = $0 }
            .modifier(NowPlayingBarBackground())
            .padding(.horizontal, 20)
            .padding(.bottom, Self.barBottomPadding)
            .task(id: playbackViewModel.currentTrackId) {
                await resolveCurrentTrackMetadataIfNeeded()
            }
            .task(id: playbackViewModel.currentTrackId) {
                guard let trackId = playbackViewModel.currentTrackId else { return }
                await trackAttributes.load(trackId: trackId)
            }
            .newPlaylistPrompt(
                isPresented: $showNewPlaylistDialog,
                trackId: playbackViewModel.currentTrackId,
                onAdded: {},
            )
            .addToPlaylistPicker(
                isPresented: $showPlaylistPicker,
                track: playbackViewModel.currentTrack,
            )
    }

    // MARK: - Player Layout

    /// The handoff's three groups: transport, the track, and the track's and output's controls.
    private var playerLayout: some View {
        HStack(spacing: 8) {
            playbackControls

            if playbackViewModel.currentTrackUri == nil, !player.isDJNarrating {
                // Music's bar, with nothing playing: the app's mark in the middle.
                HStack {
                    Spacer()
                    if let icon = NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 22, height: 22)
                            .clipShape(.circle)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 10) {
                    Button {
                        openCurrentAlbum()
                    } label: {
                        if player.isDJNarrating {
                            DJMarkView(isSpeaking: player.playback?.isPlaying ?? false, size: 34)
                        } else {
                            albumArt(size: 34)
                        }
                    }
                    .buttonStyle(.plain)
                    .contentShape(.rect)
                    .help("now_playing.open_album")

                    TrackProgress(showsTime: fit != .noTime, info: trackInfoLink)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                // The track's own menu on the cover and the text beside it: favouriting, the
                // queue, and the two ways into a playlist.
                .contextMenu {
                    if let track = playbackViewModel.currentTrack {
                        TrackContextMenu(
                            track: track,
                            currentSection: navigationCoordinator.selectedNavigationItem ?? .startpage,
                            selectionId: nil,
                            itemUid: nil,
                            showNewPlaylistDialog: $showNewPlaylistDialog,
                            showPlaylistPicker: $showPlaylistPicker,
                        )
                    }
                }
            }

            trailingControls
        }
        .padding(.leading, 14)
        .padding(.trailing, 16)
        // Over the glass the bar's labels went rainbow-fringed on a 1x display: CoreText
        // subpixel-smooths them against a backdrop the capsule only partly covers. One
        // composited layer gives them greyscale smoothing, as the system does on glass.
        .compositingGroup()
    }

    private var trailingControls: some View {
        HStack(spacing: 4) {
            if player.isDJActive {
                djIndicator
            }

            // Every device the account has, right here; the Speakers page is still a click away
            // for its detail.
            Button {
                showDevices.toggle()
            } label: {
                Image(systemName: "airplayaudio")
            }
            .named("now_playing.playing_on")
            .help("nav.speakers")
            .accessibilityLabel("nav.speakers")
            .popover(isPresented: $showDevices, arrowEdge: .bottom) {
                DevicePickerPopover(isPresented: $showDevices)
            }

            SleepTimerControl()

            VolumeControl()

            // The same accent as the queue button while the drawer is open; a plain button
            // rather than a toggle, whose selected state was a filled capsule rather than
            // the lit glyph Music's bar has.
            Button {
                windowState.isInspectorPresented.toggle()
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(windowState.isInspectorPresented ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            .buttonStyle(.plain)
            .named("inspector.title")
            .help("inspector.title")
            .accessibilityLabel("inspector.title")
        }
        .font(.system(size: 14, weight: .medium))
        .buttonStyle(.borderless)
    }

    // MARK: - Shared Components

    @ViewBuilder
    private func albumArt(size: CGFloat) -> some View {
        if let data = localTrack?.artworkData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: 6))
        } else if let url = playbackViewModel.currentTrack?.images.url(for: size, scale: displayScale) {
            let urlString = url.absoluteString
            if let cachedImage = cachedAlbumArtImage, cachedAlbumArtURL == urlString {
                // Use cached image
                cachedImage
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(.rect(cornerRadius: 6))
            } else {
                // Load new image
                RetryingAsyncImage(url: url) { phase in
                    switch phase {
                    case .empty:
                        // Offline, nothing loads until the network returns; see `Artwork`.
                        if network.isOnline {
                            ProgressView()
                                .frame(width: size, height: size)
                        } else {
                            placeholderAlbumArt(size: size)
                        }
                    case let .success(image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: size, height: size)
                            .clipShape(.rect(cornerRadius: 6))
                            .onAppear {
                                cachedAlbumArtImage = image
                                cachedAlbumArtURL = urlString
                            }
                    case .failure:
                        placeholderAlbumArt(size: size)
                    @unknown default:
                        EmptyView()
                    }
                }
            }
        } else {
            placeholderAlbumArt(size: size)
        }
    }

    private func placeholderAlbumArt(size: CGFloat) -> some View {
        Image(systemName: "music.note")
            .font(.title3)
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 6))
    }

    /// The track's title and artist, or `PlaybackViewModel.errorMessage` in their place while
    /// it is set — the one place it is shown. Two caption lines fit the same height, and the
    /// mini player has no room above the bar for a banner.
    private var trackInfo: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let message = playbackViewModel.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    // Without it the row offers one line's height, and the second line the
                    // bar has room for went unused.
                    .fixedSize(horizontal: false, vertical: true)
                    // The full text at once, not as a tooltip: a tooltip waits for the
                    // pointer to rest, and the error was often gone before it appeared.
                    .onHover { hovering in
                        playbackViewModel.isErrorMessageHeld = hovering
                        showFullErrorMessage = hovering
                    }
                    // Removed under the pointer, as when a new play clears the error, the
                    // label gets no hover exit, and a hold left on would keep later errors up.
                    .onDisappear {
                        playbackViewModel.isErrorMessageHeld = false
                        showFullErrorMessage = false
                    }
                    .popover(isPresented: $showFullErrorMessage, arrowEdge: .top) {
                        Text(message)
                            .font(.callout)
                            .frame(width: 280, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                    }
            } else if player.isDJNarrating {
                // The DJ talking, where a song's title and artist would be: a narration segment
                // has no track in the store, so the row's own mark is all that names it. The
                // waveform moves while it speaks, and the line under it is what he is saying.
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text("player.dj_speaking")
                    } icon: {
                        Image(systemName: "waveform")
                            .symbolEffect(.variableColor.iterative, isActive: player.playback?.isPlaying ?? false)
                    }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityElement(children: .combine)

                    Text(verbatim: player.djCaption ?? "Spotify DJ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            } else if let local = localTrack {
                Text(local.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: local.artist.isEmpty ? String(localized: "local_files.unknown_artist") : local.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if let track = playbackViewModel.currentTrack {
                Text(track.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(track.artistName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let attributes = trackAttributes.attributes(for: track.id) {
                        TrackAttributeBadge(attributes: attributes)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: trackAttributes.attributes(for: track.id))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: playbackViewModel.errorMessage)
    }

    /// The title and artist, clickable while something plays: the way to the album it is on.
    @ViewBuilder
    private var trackInfoLink: some View {
        if playbackViewModel.errorMessage == nil, playbackViewModel.currentTrack?.albumId != nil {
            Button {
                openCurrentAlbum()
            } label: {
                trackInfo
            }
            .buttonStyle(.plain)
            .contentShape(.rect)
            .help("now_playing.open_album")
        } else {
            trackInfo
        }
    }

    private func openCurrentAlbum() {
        guard let albumId = playbackViewModel.currentTrack?.albumId else { return }
        navigationCoordinator.navigateToAlbumSection(albumId: albumId)
    }

    private var playbackControls: some View {
        HStack(spacing: 4) {
            if !player.isDJActive {
                shuffleToggle
            }

            Button {
                if isLocalPlayback {
                    localPlayback.previous()
                } else {
                    playbackViewModel.previous()
                }
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 28, height: 34)
                    .contentShape(.rect)
            }
            .named("menu.previous_track")
            .disabled(!hasPlayback)

            Button {
                if isLocalPlayback {
                    localPlayback.togglePlayPause()
                } else if playbackViewModel.isPlaying {
                    playbackViewModel.pause()
                } else {
                    playbackViewModel.resume()
                }
            } label: {
                Image(systemName: playbackViewModel.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 21))
                    .frame(width: 36, height: 36)
                    .contentShape(.circle)
            }
            .named(playbackViewModel.isPlaying ? "action.pause" : "action.play")

            Button {
                if isLocalPlayback {
                    localPlayback.next()
                } else {
                    playbackViewModel.next()
                }
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 28, height: 34)
                    .contentShape(.rect)
            }
            .named("menu.next_track")
            .disabled(!playbackViewModel.hasNext)

            if !player.isDJActive {
                repeatButton
            }
        }
        .font(.system(size: 14, weight: .medium))
        .buttonStyle(.borderless)
    }

    private var shuffleName: LocalizedStringKey {
        playbackViewModel.isShuffleEnabled ? "shuffle.disable" : "shuffle.enable"
    }

    private var shuffleToggle: some View {
        Toggle(isOn: Binding(
            get: { playbackViewModel.isShuffleEnabled },
            set: { _ in playbackViewModel.toggleShuffle() },
        )) {
            Image(systemName: "shuffle")
        }
        .toggleStyle(.button)
        .disabled(!hasPlayback || !playbackViewModel.canShuffle)
        .accessibilityLabel(shuffleName)
        // Greyed out, it says why; a radio cannot be shuffled.
        .help(playbackViewModel.canShuffle ? shuffleName : "shuffle.unavailable")
    }

    /// Three states, so a button that steps through them rather than a toggle: off, the
    /// context, the track, as on Spotify's clients.
    private var repeatButton: some View {
        let mode = playbackViewModel.repeatMode
        return Button {
            playbackViewModel.cycleRepeat()
        } label: {
            Image(systemName: mode == .track ? "repeat.1" : "repeat")
                .foregroundStyle(mode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
        }
        // Greyed out only where it would switch repeat on and cannot: a radio. Once on, as
        // repeat-one carried into a radio, its next step leads back to off, which is allowed.
        .buttonStyle(.plain)
        .disabled(!hasPlayback || (mode == .off && !playbackViewModel.canRepeat))
        .accessibilityLabel(repeatName(mode))
        .help(mode == .off && !playbackViewModel.canRepeat ? "repeat.unavailable" : repeatName(mode))
    }

    /// The DJ's presence in the player bar: the blue capsule and mark from rustify, lit while the
    /// DJ talks, and the way into its panel and settings.
    private var djIndicator: some View {
        let speaking = player.isDJNarrating && (player.playback?.isPlaying ?? false)
        return Button {
            showDJPanel.toggle()
        } label: {
            HStack(spacing: 6) {
                DJMarkView(isSpeaking: speaking, size: fit == .everything ? 22 : 20)
                if fit == .everything {
                    VStack(alignment: .leading, spacing: 0) {
                        if player.isDJNarrating {
                            Text("player.dj_speaking")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                        } else {
                            Text("nav.dj")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        Text(verbatim: "Spotify DJ")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, fit == .everything ? 10 : 4)
            .padding(.vertical, 3)
            .contentShape(.capsule)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .help("dj.ask_title")
        .accessibilityLabel("dj.ask_title")
        .popover(isPresented: $showDJPanel, arrowEdge: .bottom) {
            DJPanelView()
                .frame(width: 364)
        }
        .onChange(of: player.isDJActive) { _, isActive in
            if !isActive {
                showDJPanel = false
            }
        }
    }

    private func repeatName(_ mode: RepeatMode) -> LocalizedStringKey {
        switch mode {
        case .off: "repeat.off"
        case .context: "repeat.context"
        case .track: "repeat.track"
        }
    }

    private func resolveCurrentTrackMetadataIfNeeded() async {
        guard let trackId = playbackViewModel.currentTrackId else { return }

        do {
            try await trackService.ensureTracksLoaded(trackIds: [trackId])
            // The task may have outlived this ID. The update is still safe because it
            // resolves PlaybackViewModel's current logical URI rather than `trackId`.
            playbackViewModel.updateNowPlayingInfo()
        } catch {
            debugLog("NowPlayingBarView", "Failed to load metadata for \(trackId): \(error)")
        }
    }
}

// MARK: - Track attributes

/// The playing track's tempo and key in a small Liquid Glass capsule, `BPM 128 · 8A`.
///
/// Only drawn when Spotify has attributes for the track; its width is bounded so a long key
/// or a narrow bar cannot push the track's title or controls out of place.
private struct TrackAttributeBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let attributes: TrackAudioAttributes

    var body: some View {
        HStack(spacing: 4) {
            if let color = attributes.keyColor {
                Circle()
                    .fill(Color(rgb: color))
                    .frame(width: 5, height: 5)
            }

            Text(verbatim: attributes.displayText)
                .font(.system(size: 9, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .glassEffect(
            .regular.tint(colorScheme == .dark ? Color.black.opacity(0.16) : Color.white.opacity(0.22)),
            in: .capsule,
        )
        .overlay {
            Capsule()
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.12 : 0.45), lineWidth: 0.5)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: attributes.displayText))
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255,
            opacity: 1,
        )
    }
}

// MARK: - Progress

/// The title row with the time beside it, and the seek slider under it, on one timeline: 10 FPS
/// under the pointer, where a drag wants it, once a second otherwise, and paused while nothing
/// plays, since each tick costs the main thread ~5 ms of SwiftUI update, all of the app's CPU
/// when idle. A seek or a new position still redraws it, through the view model. A view of its
/// own, so the ticks and the hover redraw this alone and not the bar.
private struct TrackProgress<Info: View>: View {
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(PlayerModel.self) private var player

    let showsTime: Bool
    let info: Info

    @State private var isHovering = false
    @AppStorage("nativeAudioQuality") private var nativeQualityRaw = AudioQuality.automatic.rawValue

    var body: some View {
        TimelineView(.animation(minimumInterval: isHovering ? 0.1 : 1.0, paused: !playbackViewModel.isPlaying)) { _ in
            let positionMs = playbackViewModel.interpolatedPositionMs
            // The length Control Center shows too, 0 while none is known.
            let durationMs = playbackViewModel.displayedDurationMs ?? 0
            let position = formatTrackTime(milliseconds: Int(positionMs))
            let duration = formatTrackTime(milliseconds: Int(durationMs))

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    info
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if showsTime, !player.isDJNarrating {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(verbatim: "\(position) / \(duration)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            if player.isPlayingHere, let quality = AudioQuality(rawValue: nativeQualityRaw) {
                                Text(quality.title)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .lineLimit(1)
                        .fixedSize()
                    }
                }

                if !player.isDJNarrating {
                    Slider(
                        value: Binding(
                            get: { Double(positionMs) },
                            set: { newValue in
                                let target = UInt32(newValue)
                                if LocalFile.isLocalURI(playbackViewModel.currentTrackUri ?? "") {
                                    LocalPlaybackCoordinator.shared.seek(to: target)
                                } else {
                                    playbackViewModel.seek(to: target)
                                }
                            },
                        ),
                        in: 0 ... Double(max(durationMs, 1)),
                    )
                    .controlSize(.mini)
                    .frame(height: 8)
                    // Its value is milliseconds, which accessibility would read out as they are.
                    .accessibilityLabel("now_playing.position")
                    .accessibilityValue(Text("now_playing.position_value \(position) \(duration)"))
                    .onHover { isHovering = $0 }
                }
            }
        }
    }
}

// MARK: - Sleep timer

/// Minutes until the player pauses itself: a menu while none runs, the countdown once one does.
/// A click on the running timer turns it off.
private struct SleepTimerControl: View {
    @Environment(PlaybackViewModel.self) private var playbackViewModel

    private static let choices = [15, 30, 45, 60]

    var body: some View {
        if let endsAt = playbackViewModel.sleepTimerEndsAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, endsAt.timeIntervalSince(context.date))

                Button {
                    playbackViewModel.setSleepTimer(after: nil)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "moon.zzz.fill")
                        Text(verbatim: formatTrackTime(milliseconds: Int(seconds * 1000)))
                            .monospacedDigit()
                    }
                }
                .help("sleep.cancel")
                .accessibilityLabel("sleep.menu")
                .accessibilityValue(Text(verbatim: formatTrackTime(milliseconds: Int(seconds * 1000))))
            }
        } else {
            Menu {
                ForEach(Self.choices, id: \.self) { minutes in
                    Button {
                        playbackViewModel.setSleepTimer(after: TimeInterval(minutes) * 60)
                    } label: {
                        Text("sleep.minutes \(minutes)")
                    }
                }
            } label: {
                Image(systemName: "moon.zzz")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("sleep.menu")
            .accessibilityLabel("sleep.menu")
        }
    }
}

// MARK: - Volume

/// The icon and a 72 pt slider: what `PlaybackViewModel.sliderVolume` shows, the active device's
/// volume. With no device active it is greyed. A device that controls its own volume greys it
/// too, and says so as the tooltip: a greyed-out slider says "not now", not that the device is
/// the reason. A view of its own, so a drag or a device's report redraws this alone and not the
/// bar.
private struct VolumeControl: View {
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(PlayerModel.self) private var player

    /// The slider is not in the bar: the speaker opens it, as Music's does, so the bar keeps the
    /// width for the title and time.
    @State private var isShowingSlider = false

    var body: some View {
        let volume = playbackViewModel.sliderVolume
        let refused = playbackViewModel.sliderRefused

        Button {
            isShowingSlider.toggle()
        } label: {
            Image(systemName: icon(for: volume))
                .foregroundStyle(.primary)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(helpText(refused: refused))
        .accessibilityLabel("volume.title")
        .popover(isPresented: $isShowingSlider, arrowEdge: .bottom) {
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Slider(
                    value: Binding(
                        get: { volume },
                        set: { playbackViewModel.setVolumeFromSlider($0) },
                    ),
                    in: 0 ... 1,
                )
                .controlSize(.small)
                .frame(width: 180)
                .disabled(refused)
                .accessibilityLabel("volume.title")
                .accessibilityValue(Text(volume, format: .percent.precision(.fractionLength(0))))
            }
            .padding(14)
        }
    }

    private func icon(for volume: Double) -> String {
        if volume == 0 {
            "speaker.fill"
        } else if volume < 0.5 {
            "speaker.wave.1.fill"
        } else {
            "speaker.wave.3.fill"
        }
    }

    /// Why the volume cannot be changed, if a device is the reason.
    private func helpText(refused: Bool) -> Text {
        if refused, let device = player.activeDevice {
            Text("volume.device_controls_itself \(device.name)")
        } else {
            Text("volume.title")
        }
    }
}

// MARK: - Glass Effect Background

/// Applies the bar's Liquid Glass: the floating capsule in the window.
private struct NowPlayingBarBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        // A neutral glass, not the cover's colour, with a hairline edge that separates it
        // from the page.
        content
            .glassEffect(
                .regular.tint(colorScheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.16)),
                in: .capsule,
            )
            .overlay {
                Capsule()
                    .strokeBorder(.white.opacity(colorScheme == .dark ? 0.12 : 0.5), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 5)
    }
}

extension View {
    /// Room under the end of a form, list or table, which the bar floats over: the content
    /// margin the logged-in view sets reaches a scroll view but none of these, not the region's
    /// nor their own (seen at the end of Favorites).
    func playerBarClearance() -> some View {
        safeAreaInset(edge: .bottom) {
            Spacer().frame(height: NowPlayingBarView.contentClearance)
        }
    }
}

/// The player bar's AirPlay popover: every Connect device, the active one ticked, and a click
/// that transfers playback there.
private struct DevicePickerPopover: View {
    @Binding var isPresented: Bool

    @Environment(PlayerModel.self) private var player
    @Environment(DeviceService.self) private var deviceService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("nav.speakers")
                .font(.headline)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)

            if player.devices.isEmpty {
                Text("speakers.empty")
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else {
                ForEach(player.devices) { device in
                    Button {
                        Task {
                            if await deviceService.transferPlayback(to: device) {
                                isPresented = false
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: deviceService.deviceIcon(for: device.type))
                                .frame(width: 18)
                            Text(device.name)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if device.isActive {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(.rect)
                        .background(
                            device.isActive ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(Color.clear),
                            in: .rect(cornerRadius: 6),
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()
                .padding(.vertical, 4)

            Button("nav.speakers") {
                isPresented = false
                navigationCoordinator.selectNavigationItem(.speakers)
            }
            .buttonStyle(.link)
            .padding(.horizontal, 10)
        }
        .padding(10)
        .frame(width: 280)
    }
}
