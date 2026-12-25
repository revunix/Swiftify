//
//  PlayerIntents.swift
//  SwiftifyWidgets
//
//  The buttons on the widget. Each asks the app over its loopback bridge.
//

import AppIntents
import WidgetKit

struct PlayPauseIntent: AppIntent {
    static let title: LocalizedStringResource = "widget.play_pause"
    /// A widget's button, not something to run from Shortcuts.
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await WidgetBridgeClient.send(.playPause)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct NextTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "widget.next"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await WidgetBridgeClient.send(.next)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct PreviousTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "widget.previous"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await WidgetBridgeClient.send(.previous)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
