//
//  DJInspectorView.swift
//  Swiftify
//
//  The right-hand Now Playing sidebar while Spotify's DJ owns playback: its mark, live words,
//  controls and upcoming set, using the same native drawer material and controls as the rest of
//  the inspector.
//

import SwiftUI

struct DJInspectorView: View {
    @Environment(PlayerModel.self) private var player
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(AppStore.self) private var store
    @AppStorage("skipDJVoice") private var skipDJVoice = false

    @State private var draft = ""
    @State private var lastCaption: String?
    @FocusState private var promptFocused: Bool

    private var isSpeaking: Bool {
        player.isDJNarrating
    }

    private var isVoicePlaying: Bool {
        isSpeaking && (player.playback?.isPlaying ?? false)
    }

    private var displayedCaption: String? {
        if isSpeaking { return player.djCaption }
        return lastCaption
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSend: Bool {
        !trimmedDraft.isEmpty && !playbackViewModel.djRequestInFlight
    }

    private var skipBinding: Binding<Bool> {
        Binding(
            get: { skipDJVoice },
            set: { enabled in
                skipDJVoice = enabled
                playbackViewModel.setSkipDJVoice(enabled)
            },
        )
    }

    private var upcoming: [(id: String, entry: QueueEntry, track: Track, row: PlaybackViewModel.QueueRow)] {
        let rows = player.queueEntries.nextRows(in: store.tracks).prefix(40)
        return rows.enumerated().map { offset, item in
            (item.entry.uid ?? "\(offset)-\(item.entry.trackId)", item.entry, item.track, item.row)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                captionSection
                VStack(alignment: .leading, spacing: 8) {
                    controls
                    requestField
                }
                if let current = playbackViewModel.currentTrack {
                    Divider()
                    currentSong(current)
                }
                Divider()
                queueSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 40)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            lastCaption = player.djCaption ?? lastCaption
        }
        .onChange(of: player.djCaption) { _, caption in
            if let caption, !caption.isEmpty {
                lastCaption = caption
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            DJMarkView(isSpeaking: isVoicePlaying, size: 52)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "DJ X")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                if isSpeaking {
                    Label {
                        Text("player.dj_speaking")
                    } icon: {
                        Image(systemName: "waveform")
                            .symbolEffect(.variableColor.iterative, isActive: isVoicePlaying)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "Spotify DJ")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var captionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if playbackViewModel.djRequestInFlight {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("dj.thinking")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                }
            } else if let caption = displayedCaption {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "waveform")
                        .symbolEffect(.variableColor.iterative, isActive: isVoicePlaying)
                        .foregroundStyle(isSpeaking ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .padding(.top, 1)
                    Text(verbatim: caption)
                        .font(isSpeaking ? .body : .callout)
                        .foregroundStyle(isSpeaking ? .primary : .secondary)
                        .lineLimit(isSpeaking ? 6 : 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("dj.welcome")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Toggle(isOn: skipBinding) {
                Text("dj.skip_voice")
                    .font(.callout)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("dj.skip_voice")
            .accessibilityLabel("dj.skip_voice")

            Spacer(minLength: 4)

            Button {
                if isSpeaking {
                    playbackViewModel.skipDJVoiceNow()
                } else {
                    Task { await playbackViewModel.pickDJ() }
                }
            } label: {
                Label(
                    isSpeaking ? "dj.skip_speech" : "dj.pick",
                    systemImage: isSpeaking ? "forward.end.fill" : "sparkles",
                )
                .font(.callout)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isSpeaking && playbackViewModel.djRequestInFlight)
            .help(isSpeaking ? "dj.skip_speech" : "dj.pick")
        }
    }

    private var requestField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                TextField("dj.prompt_placeholder", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.callout)
                    .focused($promptFocused)
                    .disabled(playbackViewModel.djRequestInFlight)
                    .onSubmit { submit() }
                    .submitLabel(.send)
                    .help("dj.ask_detail")

                Button {
                    submit()
                } label: {
                    Group {
                        if playbackViewModel.djRequestInFlight {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!canSend)
                .help("dj.send")
                .accessibilityLabel("dj.send")
            }

            if let error = playbackViewModel.djRequestError {
                Label {
                    Text(verbatim: error)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func currentSong(_ track: Track) -> some View {
        HStack(spacing: 10) {
            Artwork(
                images: track.images,
                size: 44,
                shape: AnyShape(.rect(cornerRadius: 6)),
                symbol: "music.note",
                symbolFont: .caption,
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(track.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(track.artistName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(track.durationFormatted)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("inspector.up_next")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(verbatim: "\(upcoming.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if upcoming.isEmpty {
                Text("inspector.nothing_playing")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(upcoming, id: \.id) { item in
                        Button {
                            if let message = item.track.unplayableMessage {
                                playbackViewModel.errorMessage = message
                            } else {
                                playbackViewModel.play(queueRow: item.row)
                            }
                        } label: {
                            DJInspectorQueueRow(track: item.track)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("queue.remove", role: .destructive) {
                                playbackViewModel.removeFromQueue(item.entry)
                            }
                        }
                    }
                }
            }
        }
    }

    private func submit() {
        let prompt = trimmedDraft
        guard !prompt.isEmpty, !playbackViewModel.djRequestInFlight else { return }
        Task {
            await playbackViewModel.requestDJ(prompt)
            if playbackViewModel.djRequestError == nil {
                draft = ""
                lastCaption = String(localized: "dj.ready")
                promptFocused = true
            }
        }
    }
}

private struct DJInspectorQueueRow: View {
    let track: Track
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 9) {
            Artwork(
                images: track.images,
                size: 30,
                shape: AnyShape(.rect(cornerRadius: 4)),
                symbol: "music.note",
                symbolFont: .caption,
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(track.name)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(track.artistName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(track.durationFormatted)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(isHovering ? Color.primary.opacity(0.06) : Color.clear, in: .rect(cornerRadius: 6))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator)
                .frame(height: 1)
                .opacity(0.5)
                .padding(.leading, 39)
        }
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .opacity(track.isPlayable ? 1 : 0.5)
        .help(ifAny: track.unplayableMessage)
    }
}
