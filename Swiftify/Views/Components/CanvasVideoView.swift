//
//  CanvasVideoView.swift
//  Swiftify
//
//  The playing track's Spotify Canvas, falling back to whatever it is given
//

import AVFoundation
import SwiftUI

/// The looping Canvas video for a track, or `placeholder` when the track has none.
///
/// Canvas is fetched from pathfinder per track and cached in the view model, including the
/// answer that there is none, so moving through a queue does not ask again for a track that
/// has no video. Playback is muted: a Canvas is a visual loop, and its own audio would fight
/// the track.
struct CanvasVideoView<Placeholder: View>: View {
    let trackURI: String
    let placeholder: Placeholder

    @State private var model = CanvasVideoModel()

    init(trackURI: String, @ViewBuilder placeholder: () -> Placeholder) {
        self.trackURI = trackURI
        self.placeholder = placeholder()
    }

    var body: some View {
        Group {
            if model.url == nil {
                placeholder
            } else {
                CanvasPlayerView(player: model.player)
            }
        }
        .task(id: trackURI) {
            await model.load(trackURI)
        }
        .onDisappear {
            model.stop()
        }
    }
}

/// The Canvas URL, its player and its loop, kept together because the looper must outlive the
/// item it loops.
@MainActor
@Observable
private final class CanvasVideoModel {
    private(set) var url: URL?

    private let api = PartnerAPI()
    private let queuePlayer = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    /// A track without a Canvas is an answer too, and asking again would not change it. The
    /// enum keeps that answer in the dictionary; a `URL?` value would remove the entry instead.
    private enum Answer {
        case canvas(URL)
        case none
    }

    private var answers: [String: Answer] = [:]

    var player: AVPlayer {
        queuePlayer
    }

    func load(_ trackURI: String) async {
        if let answer = answers[trackURI] {
            switch answer {
            case let .canvas(canvas): apply(canvas)
            case .none: apply(nil)
            }
            return
        }

        apply(nil)

        do {
            let canvas = try await api.canvas(trackURI: trackURI)
            debugLog("CanvasVideoView", "Canvas for \(trackURI): \(canvas?.absoluteString ?? "none")")
            answers[trackURI] = canvas.map(Answer.canvas) ?? Answer.none
            guard !Task.isCancelled else { return }
            apply(canvas)
        } catch {
            guard !Task.isCancelled else { return }
            debugLog("CanvasVideoView", "No Canvas for \(trackURI): \(error)")
            answers[trackURI] = Answer.none
        }
    }

    func stop() {
        looper = nil
        queuePlayer.pause()
        queuePlayer.removeAllItems()
    }

    private func apply(_ canvas: URL?) {
        url = canvas
        stop()
        guard let canvas else { return }

        let item = AVPlayerItem(url: canvas)
        looper = AVPlayerLooper(player: queuePlayer, templateItem: item)
        queuePlayer.isMuted = true
        queuePlayer.play()
    }
}

/// A layer-backed view with no player controls: a Canvas is ambient, not something to scrub.
private struct CanvasPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> CanvasPlayerLayerView {
        let view = CanvasPlayerLayerView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: CanvasPlayerLayerView, context: Context) {
        view.playerLayer.player = player
    }
}

private final class CanvasPlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUpLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUpLayer()
    }

    override func makeBackingLayer() -> CALayer {
        playerLayer
    }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }

    private func setUpLayer() {
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspectFill
    }
}
