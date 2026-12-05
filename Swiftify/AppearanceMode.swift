//
//  AppearanceMode.swift
//  Swiftify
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

/// The app's accent colour, chosen in Settings. System is the neutral choice: the app keeps its
/// own greys rather than borrowing the Mac's accent.
enum AccentChoice: String, CaseIterable, Identifiable {
    case system
    case spotify
    case blue
    case purple
    case pink
    case orange

    static let storageKey = "accentChoice"

    var id: Self {
        self
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .system: "preferences.accent.system"
        case .spotify: "preferences.accent.spotify"
        case .blue: "preferences.accent.blue"
        case .purple: "preferences.accent.purple"
        case .pink: "preferences.accent.pink"
        case .orange: "preferences.accent.orange"
        }
    }

    /// What the window is tinted with.
    ///
    /// The named accents are muted rather than the system's saturated colours: they sit on
    /// glass and on cover artwork all day, where the full-strength blue, pink and orange read
    /// as neon. Each is still recognisably its colour. System is the neutral choice.
    var color: Color {
        switch self {
        case .system: Color(nsColor: .secondaryLabelColor)
        case .spotify: Color(red: 0.30, green: 0.71, blue: 0.45)
        case .blue: Color(red: 0.40, green: 0.62, blue: 0.82)
        case .purple: Color(red: 0.61, green: 0.53, blue: 0.80)
        case .pink: Color(red: 0.84, green: 0.55, blue: 0.65)
        case .orange: Color(red: 0.85, green: 0.63, blue: 0.37)
        }
    }
}

/// The typeface the app draws, applied to every system font SwiftUI sets.
enum AppFontDesign: String, CaseIterable, Identifiable {
    case system
    case rounded
    case serif

    static let storageKey = "appFontDesign"

    var id: Self {
        self
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .system: "preferences.typeface.system"
        case .rounded: "preferences.typeface.rounded"
        case .serif: "preferences.typeface.serif"
        }
    }

    var design: Font.Design? {
        switch self {
        case .system: nil
        case .rounded: .rounded
        case .serif: .serif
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
