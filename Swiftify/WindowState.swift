//
//  WindowState.swift
//  Swiftify
//
//  Manages window state shared by the app's scenes and views.
//

import AppKit
import SwiftUI

@MainActor
@Observable
final class WindowState {
    /// Whether the Now Playing inspector shows beside the content.
    var isInspectorPresented = false
    /// Which pane the inspector shows: the queue, or the words of the track that plays.
    var showsLyrics = false

    /// Opens the inspector on its lyrics pane, as the View menu and ⌥⌘L do.
    func showLyrics() {
        isInspectorPresented = true
        showsLyrics = true
    }
}
