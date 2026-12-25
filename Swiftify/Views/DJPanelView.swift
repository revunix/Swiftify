//
//  DJPanelView.swift
//  Swiftify
//
//  Spotify's DJ: the animated mark, its live words while it speaks, requests and speech settings.
//

import SwiftUI

enum DJPalette {
    static let mint = Color(red: 0.098, green: 0.902, blue: 0.549)
    static let sky = Color(red: 0.286, green: 0.812, blue: 1)
    static let ice = Color(red: 0.824, green: 0.902, blue: 1)
    static let blue = Color(red: 0.157, green: 0.376, blue: 0.729)
    static let deep = Color(red: 0.082, green: 0.247, blue: 0.510)
}

/// Spotify's DJ mark: the folded mint loop and its teal echo on a blue orb, breathing while the
/// DJ's voice plays. Drawn on a Canvas so it stays crisp at bar and panel sizes alike.
struct DJMarkView: View {
    let isSpeaking: Bool
    var size: CGFloat = 34

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isSpeaking || reduceMotion)) { timeline in
            Canvas { context, canvasSize in
                let time = isSpeaking && !reduceMotion
                    ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100)
                    : 0
                let level = isSpeaking && !reduceMotion
                    ? 0.62 + 0.24 * sin(time * 4.1)
                    : 0
                drawDJMark(in: &context, size: min(canvasSize.width, canvasSize.height), time: time, level: level)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: DJPalette.sky.opacity(isSpeaking ? 0.55 : 0.22), radius: isSpeaking ? 9 : 4)
        .accessibilityHidden(true)
    }
}

private let djStart = CGPoint(x: -112, y: -228)
private let djEcho: [[CGPoint]] = [
    [CGPoint(x: -72, y: -249), CGPoint(x: -35, y: -265), CGPoint(x: 0, y: -265)],
    [CGPoint(x: 97, y: -265), CGPoint(x: 118, y: -149), CGPoint(x: 194, y: -123)],
    [CGPoint(x: 241, y: -105), CGPoint(x: 259, y: -55), CGPoint(x: 259, y: -4)],
    [CGPoint(x: 259, y: 65), CGPoint(x: 233, y: 129), CGPoint(x: 202, y: 167)],
]

private func djFold(inset: Double) -> [[CGPoint]] {
    let d = CGPoint(x: -inset, y: inset)
    func shifted(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x + d.x, y: y + d.y)
    }
    return [
        [CGPoint(x: -5, y: -281), shifted(37, -260), shifted(95, -165)],
        [shifted(122, -121), shifted(141, -93), shifted(178, -75)],
        [shifted(226, -51), CGPoint(x: 244, y: -14), CGPoint(x: 244, y: 40)],
        [CGPoint(x: 244, y: 85), CGPoint(x: 225, y: 138), CGPoint(x: 202, y: 167)],
    ]
}

private func djCubic(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, t: Double) -> CGPoint {
    let u = 1 - t
    let uu = u * u
    let tt = t * t
    let aWeight = uu * u
    let bWeight = 3 * uu * t
    let cWeight = 3 * u * tt
    let dWeight = tt * t
    return CGPoint(
        x: Double(a.x) * aWeight + Double(b.x) * bWeight + Double(c.x) * cWeight + Double(d.x) * dWeight,
        y: Double(a.y) * aWeight + Double(b.y) * bWeight + Double(c.y) * cWeight + Double(d.y) * dWeight,
    )
}

private func djWave(_ p: CGPoint, time: Double, level: Double, delay: Double) -> CGPoint {
    let phase = time * 1.9 - delay
    let angle = atan2(Double(p.y), Double(p.x))
    let swell = sin(3 * angle - phase) + 0.34 * sin(2 * angle + phase * 0.72 + delay)
    let factor = 1 + (0.005 + 0.050 * level) * swell
    return CGPoint(x: Double(p.x) * factor, y: Double(p.y) * factor)
}

private func drawDJMark(in context: inout GraphicsContext, size: CGFloat, time: Double, level: Double) {
    guard size > 0 else { return }
    let center = CGPoint(x: size / 2, y: size / 2)
    let pulse = 0.012 * sin(time * 1.65) + 0.016 * level
    let scale = size * (1 + pulse) / 670
    let small = max(0, min(1, (70 - size) / 46))
    let stroke = (36 + 10 * small) * scale

    func placed(_ normalized: CGPoint, delay: Double) -> CGPoint {
        let waved = djWave(normalized, time: time, level: level, delay: delay)
        return CGPoint(x: center.x + waved.x * scale, y: center.y + waved.y * scale)
    }

    let bodyRect = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    let body = Path(ellipseIn: bodyRect)
    context.fill(
        body,
        with: .linearGradient(
            Gradient(colors: [
                Color(red: 0.133, green: 0.498, blue: 0.827),
                Color(red: 0.043, green: 0.349, blue: 0.706),
                Color(red: 0.024, green: 0.239, blue: 0.525),
            ]),
            startPoint: CGPoint(x: center.x - size * 0.35, y: center.y - size * 0.45),
            endPoint: CGPoint(x: center.x + size * 0.35, y: center.y + size * 0.5),
        ),
    )

    var blueArc = Path()
    blueArc.addArc(
        center: CGPoint(x: center.x - 8 * scale, y: center.y),
        radius: 284 * scale,
        startAngle: .radians(-1.52),
        endAngle: .radians(1.52),
        clockwise: false,
    )
    context.stroke(
        blueArc,
        with: .color(Color(red: 0.078, green: 0.467, blue: 0.78)),
        style: StrokeStyle(lineWidth: 32 * scale, lineCap: .round),
    )

    var loop = Path()
    let loopSteps = 72
    for step in 0 ... loopSteps {
        let angle = 0.67 + 3.60 * Double(step) / Double(loopSteps)
        let point = CGPoint(x: -1 + 259 * cos(angle), y: 6 + 259 * sin(angle))
        let placedPoint = placed(point, delay: 0)
        if step == 0 {
            loop.move(to: placedPoint)
        } else {
            loop.addLine(to: placedPoint)
        }
    }
    context.stroke(
        loop,
        with: .color(DJPalette.mint),
        style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round),
    )

    func strokeCubic(
        start: CGPoint,
        curves: [[CGPoint]],
        color: Color,
        lineWidth: CGFloat,
        delay: Double,
    ) {
        var path = Path()
        var from = start
        path.move(to: placed(from, delay: delay))
        let steps = 24
        for curve in curves {
            for step in 1 ... steps {
                let t = Double(step) / Double(steps)
                let next = djCubic(from, curve[0], curve[1], curve[2], t: t)
                path.addLine(to: placed(next, delay: delay))
            }
            from = curve[2]
        }
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round),
        )
    }

    strokeCubic(
        start: djStart,
        curves: djEcho,
        color: Color(red: 0.102, green: 0.745, blue: 0.733),
        lineWidth: 35 * scale,
        delay: 0.55,
    )
    strokeCubic(
        start: djStart,
        curves: djFold(inset: 18 * small),
        color: DJPalette.mint,
        lineWidth: stroke,
        delay: 0,
    )

    context.stroke(body, with: .color(Color.white.opacity(0.16)), lineWidth: max(1, size * 0.018))
}

/// The floating DJ panel, styled after rustify's blue glass desk: the live words while the DJ
/// speaks, its prompt bubble, a suggestion to cycle, Skip speech / Let DJ pick and Auto-skip voice.
struct DJPanelView: View {
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(PlayerModel.self) private var player
    @Environment(\.dismiss) private var dismiss

    @AppStorage("skipDJVoice") private var skipDJVoice = false
    @State private var draft = ""
    @State private var lastCaption: String?
    @State private var sentPrompt: String?
    @State private var suggestionIndex = 0
    @FocusState private var promptFocused: Bool

    private static let suggestions = [
        String(localized: "dj.suggestion.workout"),
        String(localized: "dj.suggestion.jazz"),
        String(localized: "dj.suggestion.synthwave"),
        String(localized: "dj.suggestion.discover"),
        String(localized: "dj.suggestion.oldies"),
    ]

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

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

    private var currentSuggestion: String {
        Self.suggestions[suggestionIndex % Self.suggestions.count]
    }

    private var canSend: Bool {
        !trimmedDraft.isEmpty && !playbackViewModel.djRequestInFlight
    }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                header
                if let sentPrompt, !sentPrompt.isEmpty {
                    promptBubble(sentPrompt)
                }
                feed
                actionRow
                inputRow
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
            .padding(14)
        }
        .onAppear {
            lastCaption = player.djCaption ?? lastCaption
            promptFocused = true
        }
        .onChange(of: player.djCaption) { _, caption in
            if let caption, !caption.isEmpty {
                lastCaption = caption
            }
        }
        .onChange(of: skipDJVoice) { _, enabled in
            playbackViewModel.setSkipDJVoice(enabled)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            DJMarkView(isSpeaking: isVoicePlaying, size: 34)

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "DJ X")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.primary)
                if isSpeaking {
                    Label {
                        Text("player.dj_speaking")
                    } icon: {
                        Image(systemName: "waveform")
                            .symbolEffect(.variableColor.iterative, isActive: isVoicePlaying)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "Spotify DJ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Text("dj.skip_voice")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Toggle(isOn: $skipDJVoice) {
                    Text("dj.skip_voice")
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(DJPalette.mint)
                .help("dj.skip_voice")
                .accessibilityLabel("dj.skip_voice")
            }
            .fixedSize()

            Button {
                dismiss()
            } label: {
                Label("common.cancel", systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.mini)
            .help("common.cancel")
            .accessibilityLabel("common.cancel")
        }
    }

    private func promptBubble(_ prompt: String) -> some View {
        HStack {
            Spacer(minLength: 48)
            Text(verbatim: prompt)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(DJPalette.sky.opacity(0.32)), in: .capsule)
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private var feed: some View {
        VStack(alignment: .leading, spacing: 8) {
            if playbackViewModel.djRequestInFlight {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("dj.thinking")
                        .font(.callout.weight(.semibold))
                }
            } else if let caption = displayedCaption {
                Text(verbatim: caption)
                    .font(isSpeaking ? .body.weight(.bold) : .callout.weight(.semibold))
                    .foregroundStyle(isSpeaking ? .primary : .secondary)
                    .lineLimit(isSpeaking ? 5 : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: caption)
            } else {
                Text("dj.welcome")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
        .padding(12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button {
                if isSpeaking {
                    playbackViewModel.skipDJVoiceNow()
                } else {
                    startPicking()
                }
            } label: {
                VStack(spacing: 3) {
                    DJMarkView(isSpeaking: false, size: 22)
                    if isSpeaking {
                        Text("dj.skip_speech")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                    } else {
                        Text("dj.pick")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .frame(width: 104, height: 50)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .disabled(!isSpeaking && playbackViewModel.djRequestInFlight)
            .opacity(!isSpeaking && playbackViewModel.djRequestInFlight ? 0.55 : 1)
            .help(isSpeaking ? "dj.skip_speech" : "dj.pick")

            HStack(spacing: 8) {
                Button {
                    submit(currentSuggestion)
                } label: {
                    Text(verbatim: currentSuggestion)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50, alignment: .leading)
                        .padding(.horizontal, 12)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .disabled(playbackViewModel.djRequestInFlight)
                .opacity(playbackViewModel.djRequestInFlight ? 0.55 : 1)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        suggestionIndex = (suggestionIndex + 1) % Self.suggestions.count
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 50)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50)
        }
    }

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("dj.prompt_placeholder", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1 ... 3)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .focused($promptFocused)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                    }
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .controlSize(.mini)
            .tint(DJPalette.mint)
            .disabled(!canSend)
            .help("dj.send")
            .accessibilityLabel("dj.send")
        }
    }

    private func startPicking() {
        guard !playbackViewModel.djRequestInFlight else { return }
        Task {
            await playbackViewModel.pickDJ()
            if playbackViewModel.djRequestError == nil {
                sentPrompt = nil
                lastCaption = String(localized: "dj.ready")
            }
        }
    }

    private func submit(_ text: String? = nil) {
        let prompt = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !playbackViewModel.djRequestInFlight else { return }
        Task {
            await playbackViewModel.requestDJ(prompt)
            if playbackViewModel.djRequestError == nil {
                draft = ""
                withAnimation(.easeOut(duration: 0.24)) {
                    sentPrompt = prompt
                }
                lastCaption = String(localized: "dj.ready")
                promptFocused = true
            }
        }
    }
}
