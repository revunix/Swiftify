//
//  AppearanceMode.swift
//  Spotifly
//
//  The app-wide appearance override chosen in Settings.
//

import AppKit
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appearanceMode"

    var id: Self {
        self
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .system: "preferences.appearance.system"
        case .light: "preferences.appearance.light"
        case .dark: "preferences.appearance.dark"
        }
    }

    /// For `.preferredColorScheme(_:)`, which is what actually restyles SwiftUI windows —
    /// setting `NSApp.appearance` alone does not reach them.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Covers what `.preferredColorScheme(_:)` cannot: menus, alerts and other AppKit
    /// windows created outside the SwiftUI scenes.
    @MainActor
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// The scheme the system is in, which `.system` names instead of passing `nil`.
///
/// SwiftUI applies a `preferredColorScheme` on a hosting view inside each window and does not
/// clear it when the preference goes to `nil`, so after Light or Dark the Settings window stayed
/// in that scheme when System was picked — the colour glitch. A concrete scheme always lands, so
/// System is given the system's own.
@MainActor
@Observable
final class SystemScheme {
    private(set) var colorScheme: ColorScheme

    private var observation: NSKeyValueObservation?

    init() {
        // Nothing is forced before the first `apply()`, so this is the system's own at launch.
        colorScheme = Self.systemColorScheme
        // AppKit has no notification for this; KVO on the effective appearance is the documented
        // way to follow it.
        observation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.follow() }
        }
    }

    /// Read at launch and whenever the mode changes; the observation catches the system
    /// switching under System. While the app forces a scheme the effective appearance is that
    /// scheme, not the system's, so nothing is read then.
    func follow() {
        guard NSApp.appearance == nil else { return }
        colorScheme = Self.systemColorScheme
    }

    private static var systemColorScheme: ColorScheme {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .dark
            : .light
    }
}
