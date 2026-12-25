//
//  LyricsView.swift
//  Swiftify
//
//  The playing track's lyrics in the Now Playing drawer, line by line
//

import SwiftUI

/// The playing track's lyrics: the line being sung lit, the lines around it receding, and a click
/// on any line that seeks to it. Japanese lines carry kana over their kanji and, for Japanese,
/// Korean and Chinese, Latin letters below; line, word and fill modes decide how the active line
/// is marked while it plays.
///
/// The clock is the player's own anchor, which follows whichever device plays — this Mac, or a
/// phone — so the words move with what is heard, and stop with it: `TimelineView` asks for a tick
/// four times a second in line mode and more often in word and fill modes while something plays,
/// and for none while it does not.
struct LyricsView: View {
    let track: Track

    @Environment(LyricsService.self) private var lyricsService
    @Environment(PlaybackViewModel.self) private var playbackViewModel

    @AppStorage("lyricsShowFurigana") private var furiganaEnabled = true
    @AppStorage("lyricsShowRomanization") private var romanizationEnabled = true
    @AppStorage("lyricsHighlightMode") private var highlightMode: LyricHighlightMode = .line

    @State private var load: Load = .loading
    @State private var readings: [LineReading] = []
    @State private var readingsTrackId: String?
    @State private var readingAvailability = LyricsReadings.Availability(showsFurigana: false, showsRomanization: false)

    private enum Load: Equatable {
        case loading
        case loaded(Lyrics?)
        case failed
    }

    var body: some View {
        Group {
            switch load {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case let .loaded(lyrics):
                if let lyrics {
                    lines(lyrics)
                } else {
                    ContentUnavailableView("lyrics.none", systemImage: "text.alignleft")
                }

            case .failed:
                ContentUnavailableView {
                    Label("lyrics.failed", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("action.try_again") {
                        Task { await loadLyrics() }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: track.id) {
            await loadLyrics()
        }
    }

    // MARK: - Controls

    /// Liquid Glass chips for what a line can show: furigana and romanization only where the
    /// lyrics have the scripts for them, and the active line's highlight mode.
    private var controls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if readingAvailability.showsFurigana {
                        toggleChip(Text("lyrics.furigana"), isOn: furiganaEnabled) {
                            furiganaEnabled.toggle()
                        }
                    }
                    if readingAvailability.showsRomanization {
                        toggleChip(Text("lyrics.romanization"), isOn: romanizationEnabled) {
                            romanizationEnabled.toggle()
                        }
                    }
                    ForEach(LyricHighlightMode.allCases, id: \.self) { mode in
                        modeChip(mode)
                    }
                }
                .padding(.horizontal, 16)
                .focusable(false)
            }
            .padding(.vertical, 6)
        }
        .focusable(false)
    }

    @ViewBuilder
    private func toggleChip(_ title: Text, isOn: Bool, action: @escaping () -> Void) -> some View {
        let chip = Button(action: action) {
            title
                .font(.callout)
                .padding(.horizontal, 10)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .help(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])

        if isOn {
            chip.buttonStyle(.glassProminent)
        } else {
            chip.buttonStyle(.glass)
        }
    }

    @ViewBuilder
    private func modeChip(_ mode: LyricHighlightMode) -> some View {
        let title = modeTitle(mode)
        let chip = Button {
            highlightMode = mode
        } label: {
            title
                .font(.callout)
                .padding(.horizontal, 10)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .help(title)
        .accessibilityAddTraits(highlightMode == mode ? .isSelected : [])

        if highlightMode == mode {
            chip.buttonStyle(.glassProminent)
        } else {
            chip.buttonStyle(.glass)
        }
    }

    private func modeTitle(_ mode: LyricHighlightMode) -> Text {
        switch mode {
        case .line:
            return Text("lyrics.highlight.line")
        case .word:
            return Text("lyrics.highlight.word")
        case .fill:
            return Text("lyrics.highlight.fill")
        }
    }

    // MARK: - Lines

    private func lines(_ lyrics: Lyrics) -> some View {
        let models = renderModels(for: lyrics)
        let interval: TimeInterval = highlightMode == .line ? 0.25 : 0.05

        return VStack(spacing: 0) {
            controls

            TimelineView(.animation(minimumInterval: interval, paused: !playbackViewModel.isPlaying)) { _ in
                let positionMs = Int(playbackViewModel.interpolatedPositionMs)
                let active = LyricTiming.activeIndex(in: lyrics.lines, at: positionMs)
                let progress = active.map { index in
                    LyricTiming.progress(
                        at: positionMs,
                        in: lyrics.lines,
                        index: index,
                        trackDurationMs: track.durationMs,
                    )
                } ?? 0

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                                lineView(
                                    line,
                                    index: index,
                                    active: active,
                                    progress: progress,
                                    model: index < models.count ? models[index] : .empty,
                                )
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    // The line being sung sits in the middle of the drawer, so the one that
                    // follows is where the eye already is.
                    .onAppear { proxy.scrollTo(active, anchor: .center) }
                    .onChange(of: active) { _, new in
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(new, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func lineView(
        _ line: LyricsLine,
        index: Int,
        active: Int?,
        progress: Double,
        model: LineRenderModel,
    ) -> some View {
        let distance = active.map { abs($0 - index) }
        let isActive = distance == 0
        let font = Font.system(size: 15, weight: isActive ? .semibold : .regular)

        return Button {
            // A line begins where its stamp says, so a tap goes there and the line lights as the
            // player reports the new position.
            playbackViewModel.seek(to: UInt32(clamping: line.startMs))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                lyricContent(model: model, isActive: isActive, progress: progress, font: font)

                if let roman = model.roman, !roman.isEmpty {
                    Text(verbatim: roman)
                        .font(.system(size: 11, weight: isActive ? .medium : .regular))
                        .foregroundStyle(isActive ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .opacity(opacity(distance))
            // Beyond a couple of lines the words stop competing with the one that matters.
            .blur(radius: distance.map { $0 > 3 ? 1 : 0 } ?? 1)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(index)
        .accessibilityHint("lyrics.seek")
    }

    @ViewBuilder
    private func lyricContent(
        model: LineRenderModel,
        isActive: Bool,
        progress: Double,
        font: Font,
    ) -> some View {
        let currentWord = isActive && highlightMode == .word
            ? LyricTiming.wordIndex(at: progress, in: model.words)
            : nil

        if isActive, highlightMode == .fill {
            ZStack(alignment: .leading) {
                layeredContent(model: model, layer: .fillBase, font: font)
                if progress > 0 {
                    layeredContent(model: model, layer: .fillLit, font: font)
                        .mask {
                            Rectangle()
                                .fill(.black)
                                .scaleEffect(x: min(max(progress, 0), 1), anchor: .leading)
                        }
                }
            }
        } else if isActive, highlightMode == .word {
            layeredContent(model: model, layer: .word(current: currentWord), font: font)
        } else if isActive {
            layeredContent(model: model, layer: .line, font: font)
        } else {
            layeredContent(model: model, layer: .inactive, font: font)
        }
    }

    @ViewBuilder
    private func layeredContent(model: LineRenderModel, layer: LyricLayer, font: Font) -> some View {
        let hasRuby = furiganaEnabled && model.runs.contains { $0.ruby != nil }

        if hasRuby {
            RubyFlowLayout(rowSpacing: 2) {
                ForEach(model.runs) { run in
                    RubyColumn(
                        run: run,
                        font: font,
                        style: style(for: run, words: model.words, layer: layer),
                    )
                }
            }
        } else {
            combinedText(model: model, layer: layer)
                .font(font)
        }
    }

    private func combinedText(model: LineRenderModel, layer: LyricLayer) -> Text {
        var result = Text(verbatim: "")
        for run in model.runs {
            result = result + Text(verbatim: run.text).foregroundStyle(style(for: run, words: model.words, layer: layer))
        }
        return result
    }

    private func style(for run: LyricRun, words: [LyricWord], layer: LyricLayer) -> AnyShapeStyle {
        switch layer {
        case .inactive:
            return AnyShapeStyle(.secondary)
        case .line:
            return AnyShapeStyle(.primary)
        case .fillBase:
            return AnyShapeStyle(.primary.opacity(0.28))
        case .fillLit:
            return AnyShapeStyle(.primary)
        case let .word(current):
            guard let current else { return AnyShapeStyle(.primary) }
            return runIsLit(run, words: words, currentWord: current)
                ? AnyShapeStyle(.primary)
                : AnyShapeStyle(.secondary)
        }
    }

    private func runIsLit(_ run: LyricRun, words: [LyricWord], currentWord: Int) -> Bool {
        if let index = LyricTiming.wordIndex(containingByte: run.byteStart, in: words) {
            return index <= currentWord
        }
        if let preceding = words.lastIndex(where: { $0.end <= run.byteStart }) {
            return preceding <= currentWord
        }
        return false
    }

    // MARK: - Models

    private func renderModels(for lyrics: Lyrics) -> [LineRenderModel] {
        let aligned = readingsTrackId == track.id && readings.count == lyrics.lines.count ? readings : []

        return lyrics.lines.enumerated().map { index, line in
            let reading = index < aligned.count ? aligned[index] : nil
            let words = LyricTiming.words(in: line.text)
            let useRuby = furiganaEnabled && (reading?.hasRuby ?? false)
            let runs = Self.makeRuns(
                text: line.text,
                reading: reading,
                words: words,
                useRuby: useRuby,
                splitAtWords: highlightMode == .word || useRuby,
            )
            let roman = romanizationEnabled ? reading?.roman : nil

            return LineRenderModel(
                runs: runs,
                words: words,
                roman: (roman?.isEmpty == false) ? roman : nil,
            )
        }
    }

    /// Cuts a line at its ruby spans and, for word karaoke and ruby layout, at its word edges.
    private static func makeRuns(
        text: String,
        reading: LineReading?,
        words: [LyricWord],
        useRuby: Bool,
        splitAtWords: Bool,
    ) -> [LyricRun] {
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty else { return [] }

        let rubies: [Ruby] = useRuby
            ? (reading?.ruby ?? [])
                .filter { $0.start >= 0 && $0.end > $0.start && $0.end <= bytes.count }
                .sorted { $0.start < $1.start }
            : []

        var boundaries: Set<Int> = [0, bytes.count]
        for ruby in rubies {
            boundaries.insert(ruby.start)
            boundaries.insert(ruby.end)
        }
        if splitAtWords {
            for word in words {
                for boundary in [word.start, word.end] where boundary >= 0 && boundary <= bytes.count {
                    let insideRuby = rubies.contains { $0.start < boundary && boundary < $0.end }
                    if !insideRuby {
                        boundaries.insert(boundary)
                    }
                }
            }
        }

        let sorted = boundaries.sorted()
        var runs: [LyricRun] = []
        for index in 0..<(sorted.count - 1) {
            let start = sorted[index]
            let end = sorted[index + 1]
            guard end > start else { continue }
            let ruby = rubies.first { $0.start == start && $0.end == end }?.text
            let text = String(decoding: bytes[start..<end], as: UTF8.self)
            runs.append(LyricRun(id: runs.count, byteStart: start, byteEnd: end, text: text, ruby: ruby))
        }
        return runs
    }

    /// Lines read like a page: the one being sung at full strength, its neighbours fading with
    /// the distance, and everything beyond them a backdrop.
    private func opacity(_ distance: Int?) -> Double {
        switch distance {
        case 0: 1
        case 1: 0.6
        case 2: 0.45
        default: 0.3
        }
    }

    // MARK: - Loading

    private func loadLyrics() async {
        let requestedTrackId = track.id
        load = .loading
        readings = []
        readingsTrackId = nil
        readingAvailability = LyricsReadings.Availability(showsFurigana: false, showsRomanization: false)

        do {
            let lyrics = try await lyricsService.lyrics(for: track)
            load = .loaded(lyrics)

            guard let lyrics, !lyrics.lines.isEmpty else { return }
            let texts = lyrics.lines.map(\.text)
            let availability = LyricsReadings.availability(in: texts)
            readingAvailability = availability
            guard availability.showsFurigana || availability.showsRomanization else { return }

            readingsTrackId = requestedTrackId
            let computed = await LyricsReadings.readings(for: texts)
            guard !Task.isCancelled, readingsTrackId == requestedTrackId else { return }
            readings = computed
        } catch is CancellationError {
            // The pane closed or the track changed; the service keeps the load going.
        } catch {
            guard !Task.isCancelled else { return }
            debugLog("LyricsService", "\(track.id): lyrics failed — \(error)")
            load = .failed
        }
    }
}

// MARK: - Line rendering

private struct LyricRun: Identifiable {
    let id: Int
    let byteStart: Int
    let byteEnd: Int
    let text: String
    /// Kana written over this run, when it is a kanji span with a reading.
    let ruby: String?
}

private struct LineRenderModel {
    let runs: [LyricRun]
    let words: [LyricWord]
    let roman: String?

    static let empty = LineRenderModel(runs: [], words: [], roman: nil)
}

private enum LyricLayer {
    case inactive
    case line
    case word(current: Int?)
    case fillBase
    case fillLit
}

/// One ruby span, with its kana centred above the base text.
private struct RubyColumn: View {
    let run: LyricRun
    let font: Font
    let style: AnyShapeStyle

    var body: some View {
        VStack(alignment: .center, spacing: 1) {
            Text(verbatim: run.ruby ?? " ")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(run.ruby == nil ? AnyShapeStyle(Color.clear) : style)
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(run.ruby == nil)

            Text(verbatim: run.text)
                .font(font)
                .foregroundStyle(style)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// Lays ruby columns out in a row, wrapping at the available width. Columns share a ruby slot
/// height, so bottom-aligned base text keeps one baseline across a row.
private struct RubyFlowLayout: Layout {
    var rowSpacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? .greatestFiniteMagnitude
        let rows = Self.rows(subviews: subviews, maxWidth: limit)
        var width: CGFloat = 0
        var height: CGFloat = 0

        for (rowIndex, row) in rows.enumerated() {
            var rowWidth: CGFloat = 0
            var rowHeight: CGFloat = 0
            for index in row {
                let size = subviews[index].sizeThatFits(.unspecified)
                rowWidth += size.width
                rowHeight = max(rowHeight, size.height)
            }
            width = max(width, rowWidth)
            height += rowHeight
            if rowIndex < rows.count - 1 {
                height += rowSpacing
            }
        }

        let fittedWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? width
        return CGSize(width: fittedWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = Self.rows(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY

        for row in rows {
            var rowHeight: CGFloat = 0
            for index in row {
                rowHeight = max(rowHeight, subviews[index].sizeThatFits(.unspecified).height)
            }

            var x = bounds.minX
            for index in row {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + rowHeight - size.height),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: size.width, height: size.height),
                )
                x += size.width
            }
            y += rowHeight + rowSpacing
        }
    }

    private static func rows(subviews: Subviews, maxWidth: CGFloat) -> [[Int]] {
        var rows: [[Int]] = []
        var current: [Int] = []
        var width: CGFloat = 0

        for index in 0..<subviews.count {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !current.isEmpty, width + size.width > maxWidth {
                rows.append(current)
                current = []
                width = 0
            }
            current.append(index)
            width += size.width
        }
        if !current.isEmpty {
            rows.append(current)
        }
        return rows
    }
}
