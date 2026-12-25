//
//  ThemeChoice.swift
//  Swiftify
//
//  The custom themes offered in Settings: built-in palettes over the native Liquid Glass
//  windows, plus a small, strictly validated custom-property parser for an optional override.
//  Nothing here executes CSS; only the handful of `--swiftify-*` values below are read.
//

import AppKit
import SwiftUI

// MARK: - Colours

/// A concrete sRGB colour, kept as components so themes can be encoded and compared.
nonisolated struct ThemeColor: Codable, Equatable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        func clamp(_ value: Double) -> Double {
            min(max(value.isFinite ? value : 0, 0), 1)
        }
        self.red = clamp(red)
        self.green = clamp(green)
        self.blue = clamp(blue)
        self.alpha = clamp(alpha)
    }

    init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard [3, 4, 6, 8].contains(digits.count) else { return nil }
        let bytes = Array(digits.utf8)
        guard bytes.allSatisfy({ Self.nibble($0) != nil }) else { return nil }
        let values = bytes.compactMap { Self.nibble($0) }

        func pair(_ high: Double, _ low: Double) -> Double {
            (high * 16 + low) / 255
        }

        switch values.count {
        case 3:
            self.init(
                red: values[0] * 17 / 255,
                green: values[1] * 17 / 255,
                blue: values[2] * 17 / 255,
            )
        case 4:
            self.init(
                red: values[0] * 17 / 255,
                green: values[1] * 17 / 255,
                blue: values[2] * 17 / 255,
                alpha: values[3] * 17 / 255,
            )
        case 6:
            self.init(
                red: pair(values[0], values[1]),
                green: pair(values[2], values[3]),
                blue: pair(values[4], values[5]),
            )
        default:
            self.init(
                red: pair(values[0], values[1]),
                green: pair(values[2], values[3]),
                blue: pair(values[4], values[5]),
                alpha: pair(values[6], values[7]),
            )
        }
    }

    private static func nibble(_ byte: UInt8) -> Double? {
        switch byte {
        case 48 ... 57: Double(byte - 48)
        case 65 ... 70: Double(byte - 55)
        case 97 ... 102: Double(byte - 87)
        default: nil
        }
    }

    static func hex(_ hex: String, alpha: Double = 1) -> ThemeColor {
        guard let color = ThemeColor(hex: hex) else { return .clear }
        return color.withAlpha(alpha)
    }

    static let clear = ThemeColor(red: 0, green: 0, blue: 0, alpha: 0)

    func withAlpha(_ alpha: Double) -> ThemeColor {
        ThemeColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    var isClear: Bool {
        alpha <= 0.0005
    }

    var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    var hexString: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        if alpha < 0.999 {
            let a = Int((alpha * 255).rounded())
            return String(format: "#%02X%02X%02X%02X", r, g, b, a)
        }
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

@MainActor
extension ThemeColor {
    /// The colour a SwiftUI `ColorPicker` hands back, converted into the stored sRGB form.
    init?(color: Color) {
        let resolved = color.resolve(in: EnvironmentValues())
        self.init(
            red: Double(resolved.red),
            green: Double(resolved.green),
            blue: Double(resolved.blue),
            alpha: Double(resolved.opacity),
        )
    }

    /// The neutral fallback for the default palette: `AccentChoice`'s colours, resolved as
    /// concrete sRGB values so a theme always has one accent to encode and compare.
    static func accent(_ choice: AccentChoice, colorScheme: ColorScheme) -> ThemeColor {
        switch choice {
        case .system:
            colorScheme == .dark ? ThemeColor.hex("#D0D0D6") : ThemeColor.hex("#59595F")
        case .spotify:
            ThemeColor(red: 0.30, green: 0.71, blue: 0.45)
        case .blue:
            ThemeColor(red: 0.40, green: 0.62, blue: 0.82)
        case .purple:
            ThemeColor(red: 0.61, green: 0.53, blue: 0.80)
        case .pink:
            ThemeColor(red: 0.84, green: 0.55, blue: 0.65)
        case .orange:
            ThemeColor(red: 0.85, green: 0.63, blue: 0.37)
        }
    }
}

// MARK: - Palette

nonisolated enum ThemeTextContrast: String, Codable, CaseIterable, Sendable {
    case standard
    case elevated
    case high

    var primaryOpacity: Double {
        switch self {
        case .standard: 0.95
        case .elevated: 0.98
        case .high: 1
        }
    }

    var secondaryOpacity: Double {
        switch self {
        case .standard: 0.62
        case .elevated: 0.78
        case .high: 0.92
        }
    }
}

nonisolated enum ThemeSchemePreference: String, Codable, Sendable {
    case system
    case light
    case dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// What one built-in theme contributes before the user's custom accent or CSS override.
nonisolated struct ThemePalette: Equatable, Sendable {
    var accent: ThemeColor?
    var backdropTop: ThemeColor
    var backdropBottom: ThemeColor
    var glassDarkness: Double
    var glassTint: ThemeColor?
    var sidebarTint: ThemeColor?
    var textContrast: ThemeTextContrast
    var preferredScheme: ThemeSchemePreference
}

nonisolated enum ThemePreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case liquidGlass
    case midnight
    case abyss
    case sunset
    case forest
    case monochrome
    case spotifyGreen
    case highContrast

    var id: Self {
        self
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .liquidGlass: "preferences.theme.liquid_glass"
        case .midnight: "preferences.theme.midnight"
        case .abyss: "preferences.theme.abyss"
        case .sunset: "preferences.theme.sunset"
        case .forest: "preferences.theme.forest"
        case .monochrome: "preferences.theme.monochrome"
        case .spotifyGreen: "preferences.theme.spotify_green"
        case .highContrast: "preferences.theme.high_contrast"
        }
    }

    var palette: ThemePalette {
        switch self {
        case .liquidGlass:
            ThemePalette(
                accent: nil,
                backdropTop: .clear,
                backdropBottom: .clear,
                glassDarkness: 0,
                glassTint: nil,
                sidebarTint: nil,
                textContrast: .standard,
                preferredScheme: .system,
            )
        case .midnight:
            ThemePalette(
                accent: .hex("#7C8CFF"),
                backdropTop: .hex("#0B1026", alpha: 0.55),
                backdropBottom: .hex("#04060F", alpha: 0.78),
                glassDarkness: 0.35,
                glassTint: nil,
                sidebarTint: .hex("#111A3D", alpha: 0.42),
                textContrast: .standard,
                preferredScheme: .system,
            )
        case .abyss:
            ThemePalette(
                accent: .hex("#35C5E8"),
                backdropTop: .hex("#04202B", alpha: 0.56),
                backdropBottom: .hex("#01070D", alpha: 0.80),
                glassDarkness: 0.40,
                glassTint: nil,
                sidebarTint: .hex("#062B3A", alpha: 0.45),
                textContrast: .standard,
                preferredScheme: .system,
            )
        case .sunset:
            ThemePalette(
                accent: .hex("#FF8A5B"),
                backdropTop: .hex("#3A1630", alpha: 0.52),
                backdropBottom: .hex("#120812", alpha: 0.76),
                glassDarkness: 0.30,
                glassTint: nil,
                sidebarTint: .hex("#2A1028", alpha: 0.44),
                textContrast: .standard,
                preferredScheme: .system,
            )
        case .forest:
            ThemePalette(
                accent: .hex("#62C98B"),
                backdropTop: .hex("#0D2A1C", alpha: 0.55),
                backdropBottom: .hex("#04110B", alpha: 0.78),
                glassDarkness: 0.38,
                glassTint: nil,
                sidebarTint: .hex("#0A2418", alpha: 0.45),
                textContrast: .standard,
                preferredScheme: .system,
            )
        case .monochrome:
            ThemePalette(
                accent: .hex("#C8C8CE"),
                backdropTop: .hex("#2B2B2E", alpha: 0.50),
                backdropBottom: .hex("#0A0A0B", alpha: 0.78),
                glassDarkness: 0.42,
                glassTint: nil,
                sidebarTint: .hex("#1F1F22", alpha: 0.50),
                textContrast: .standard,
                preferredScheme: .system,
            )
        case .spotifyGreen:
            ThemePalette(
                accent: .hex("#1ED760"),
                backdropTop: .hex("#0F2418", alpha: 0.55),
                backdropBottom: .hex("#04100A", alpha: 0.78),
                glassDarkness: 0.35,
                glassTint: nil,
                sidebarTint: .hex("#0B1F14", alpha: 0.45),
                textContrast: .standard,
                preferredScheme: .system,
            )
        case .highContrast:
            ThemePalette(
                accent: .hex("#FFD60A"),
                backdropTop: .hex("#000000", alpha: 0.92),
                backdropBottom: .hex("#000000", alpha: 0.96),
                glassDarkness: 0.85,
                glassTint: nil,
                sidebarTint: .hex("#000000", alpha: 0.80),
                textContrast: .high,
                preferredScheme: .dark,
            )
        }
    }
}

// MARK: - Choice

/// The persisted theme choice: a built-in palette, plus an optional accent that overrides the
/// palette's own. Stored as JSON in `@AppStorage(ThemeChoice.storageKey)`.
nonisolated struct ThemeChoice: Codable, Equatable, Hashable, Sendable {
    static let storageKey = "themeChoice"
    static let customCSSKey = "themeCustomCSS"
    static let defaultChoice = ThemeChoice()

    var preset: ThemePreset
    var customAccentHex: String?

    init(preset: ThemePreset = .liquidGlass, customAccentHex: String? = nil) {
        self.preset = preset
        self.customAccentHex = Self.normalizedCustomAccent(customAccentHex)
    }

    private enum CodingKeys: String, CodingKey {
        case preset
        case customAccentHex
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try container.decodeIfPresent(ThemePreset.self, forKey: .preset) ?? .liquidGlass
        let accent = try container.decodeIfPresent(String.self, forKey: .customAccentHex)
        self.init(preset: preset, customAccentHex: accent)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(preset, forKey: .preset)
        try container.encodeIfPresent(customAccentHex, forKey: .customAccentHex)
    }

    var customAccent: ThemeColor? {
        customAccentHex.flatMap(ThemeColor.init(hex:))
    }

    func sanitized() -> ThemeChoice {
        ThemeChoice(preset: preset, customAccentHex: customAccentHex)
    }

    static func normalizedCustomAccent(_ hex: String?) -> String? {
        guard let hex, let color = ThemeColor(hex: hex) else { return nil }
        return color.hexString
    }
}

extension ThemeChoice: RawRepresentable {
    init?(rawValue: String) {
        guard let data = rawValue.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ThemeChoice.self, from: data) else { return nil }
        self = decoded.sanitized()
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(sanitized())) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Custom CSS

nonisolated struct ThemeCSSOverrides: Codable, Equatable, Sendable {
    var accent: ThemeColor?
    var backdropTop: ThemeColor?
    var backdropBottom: ThemeColor?
    var glassDarkness: Double?
    var glassTint: ThemeColor?
    var sidebarTint: ThemeColor?
    var textContrast: ThemeTextContrast?

    var isEmpty: Bool {
        accent == nil && backdropTop == nil && backdropBottom == nil
            && glassDarkness == nil && glassTint == nil && sidebarTint == nil && textContrast == nil
    }
}

nonisolated enum ThemeCSSIssue: Equatable, Sendable {
    case tooLong
    case unterminatedComment
    case unsafeContent
    case invalidValue(property: String)
}

nonisolated struct ThemeCSSParseResult: Equatable, Sendable {
    var overrides = ThemeCSSOverrides()
    var appliedCount = 0
    var issues: [ThemeCSSIssue] = []

    var isValid: Bool {
        issues.isEmpty
    }
}

/// Reads only the app's own custom properties from a small CSS-like text:
/// `--swiftify-accent`, `--swiftify-backdrop`, `--swiftify-glass`, `--swiftify-sidebar` and
/// `--swiftify-text-contrast`. Selectors and other declarations are ignored; input containing
/// scripts, URLs or imports is rejected whole rather than executed or fetched.
nonisolated enum ThemeCSSParser {
    static let storageKey = ThemeChoice.customCSSKey
    static let maxLength = 16_384
    private static let maxIssues = 12

    static let sample = """
    :root {
      --swiftify-accent: #7c8cff;
      --swiftify-backdrop: linear-gradient(#0b1026, #04060f);
      --swiftify-glass: 0.35;
      --swiftify-sidebar: #0e1533;
    }
    """

    static func parse(_ source: String) -> ThemeCSSParseResult {
        var result = ThemeCSSParseResult()
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return result }
        guard source.count <= maxLength else {
            result.issues.append(.tooLong)
            return result
        }

        let stripped = stripCommentsAndControls(source)
        guard !stripped.unterminated else {
            result.issues.append(.unterminatedComment)
            return result
        }
        guard forbiddenToken(in: stripped.text) == nil else {
            result.issues.append(.unsafeContent)
            return result
        }

        let normalized = stripped.text
            .replacingOccurrences(of: "{", with: ";")
            .replacingOccurrences(of: "}", with: ";")

        func addIssue(_ issue: ThemeCSSIssue) {
            guard result.issues.count < maxIssues, !result.issues.contains(issue) else { return }
            result.issues.append(issue)
        }

        for rawDeclaration in normalized.split(separator: ";") {
            let declaration = rawDeclaration.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colon = declaration.firstIndex(of: ":") else { continue }
            let property = declaration[..<colon]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard property.hasPrefix("--swiftify-") else { continue }

            var value = declaration[declaration.index(after: colon)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if value.lowercased().hasSuffix("!important") {
                value = String(value.dropLast("!important".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !value.isEmpty else {
                addIssue(.invalidValue(property: property))
                continue
            }

            switch property {
            case "--swiftify-accent":
                guard let color = parseColor(value) else {
                    addIssue(.invalidValue(property: property))
                    continue
                }
                result.overrides.accent = color
                result.appliedCount += 1

            case "--swiftify-backdrop":
                guard let pair = parseBackdrop(value) else {
                    addIssue(.invalidValue(property: property))
                    continue
                }
                result.overrides.backdropTop = pair.top
                result.overrides.backdropBottom = pair.bottom
                result.appliedCount += 1

            case "--swiftify-glass":
                if let color = parseColor(value) {
                    result.overrides.glassTint = color
                    result.appliedCount += 1
                } else if let darkness = parseUnitInterval(value) {
                    result.overrides.glassDarkness = darkness
                    result.appliedCount += 1
                } else {
                    addIssue(.invalidValue(property: property))
                }

            case "--swiftify-sidebar":
                guard let color = parseColor(value) else {
                    addIssue(.invalidValue(property: property))
                    continue
                }
                result.overrides.sidebarTint = color
                result.appliedCount += 1

            case "--swiftify-text-contrast":
                guard let contrast = parseTextContrast(value) else {
                    addIssue(.invalidValue(property: property))
                    continue
                }
                result.overrides.textContrast = contrast
                result.appliedCount += 1

            default:
                addIssue(.invalidValue(property: property))
            }
        }

        return result
    }

    // MARK: Input cleanup

    private static func stripCommentsAndControls(_ source: String) -> (text: String, unterminated: Bool) {
        let scalars = Array(source.unicodeScalars)
        var output = ""
        var index = 0
        var inComment = false

        while index < scalars.count {
            let scalar = scalars[index]
            if inComment {
                if scalar.value == 42, index + 1 < scalars.count, scalars[index + 1].value == 47 {
                    inComment = false
                    output.unicodeScalars.append(Unicode.Scalar(32)!)
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            if scalar.value == 47, index + 1 < scalars.count, scalars[index + 1].value == 42 {
                inComment = true
                index += 2
                continue
            }
            switch scalar.value {
            case 9, 10:
                output.unicodeScalars.append(scalar)
            case 13:
                output.unicodeScalars.append(Unicode.Scalar(10)!)
            case 32...:
                output.unicodeScalars.append(scalar)
            default:
                break
            }
            index += 1
        }
        return (output, inComment)
    }

    private static let forbiddenTokens = [
        "url(", "@import", "@namespace", "@charset", "expression(", "javascript:", "vbscript:",
        "data:", "behavior:", "-moz-binding", "http://", "https://", "</", "<script",
    ]

    private static func forbiddenToken(in text: String) -> String? {
        let lower = text.lowercased()
        return forbiddenTokens.first { lower.contains($0) }
    }

    // MARK: Values

    private static func parseTextContrast(_ raw: String) -> ThemeTextContrast? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "standard", "normal": .standard
        case "elevated": .elevated
        case "high": .high
        default: nil
        }
    }

    private static func parseUnitInterval(_ raw: String) -> Double? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var percent = false
        if value.hasSuffix("%") {
            percent = true
            value = String(value.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if value.hasPrefix(".") {
            value = "0" + value
        }
        guard let number = Double(value), number.isFinite else { return nil }
        let fraction = percent ? number / 100 : number
        guard fraction >= 0, fraction <= 1 else { return nil }
        return fraction
    }

    private static func parseChannels(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix("%") {
            guard let number = Double(value.dropLast()), number.isFinite, number >= 0, number <= 100 else { return nil }
            return number / 100
        }
        guard let number = Double(value), number.isFinite, number >= 0, number <= 255 else { return nil }
        return number / 255
    }

    private static func parseAlpha(_ raw: String) -> Double? {
        parseUnitInterval(raw)
    }

    static func parseColor(_ raw: String) -> ThemeColor? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("#") {
            return ThemeColor(hex: value)
        }
        let lower = value.lowercased()
        if let inner = functionArguments(lower, name: "rgb") ?? functionArguments(lower, name: "rgba") {
            let slashParts = inner.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard slashParts.count <= 2 else { return nil }
            let channels = slashParts[0]
                .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" || $0 == "\n" })
                .map(String.init)
            guard channels.count == 3 || (channels.count == 4 && slashParts.count == 1) else { return nil }
            guard let red = parseChannels(channels[0]),
                  let green = parseChannels(channels[1]),
                  let blue = parseChannels(channels[2]) else { return nil }
            var alpha = 1.0
            if channels.count == 4 {
                guard let parsed = parseAlpha(channels[3]) else { return nil }
                alpha = parsed
            }
            if slashParts.count == 2 {
                guard let parsed = parseAlpha(slashParts[1]) else { return nil }
                alpha = parsed
            }
            return ThemeColor(red: red, green: green, blue: blue, alpha: alpha)
        }
        if let inner = functionArguments(lower, name: "hsl") ?? functionArguments(lower, name: "hsla") {
            return parseHSL(inner)
        }
        return namedColors[lower]
    }

    private static let namedColors: [String: ThemeColor] = [
        "black": .hex("#000000"),
        "white": .hex("#FFFFFF"),
        "gray": .hex("#808080"),
        "grey": .hex("#808080"),
        "red": .hex("#FF0000"),
        "orange": .hex("#FFA500"),
        "yellow": .hex("#FFFF00"),
        "green": .hex("#008000"),
        "blue": .hex("#0000FF"),
        "purple": .hex("#800080"),
        "pink": .hex("#FFC0CB"),
        "cyan": .hex("#00FFFF"),
        "aqua": .hex("#00FFFF"),
        "teal": .hex("#008080"),
        "magenta": .hex("#FF00FF"),
        "fuchsia": .hex("#FF00FF"),
        "silver": .hex("#C0C0C0"),
        "maroon": .hex("#800000"),
        "olive": .hex("#808000"),
        "lime": .hex("#00FF00"),
        "navy": .hex("#000080"),
        "transparent": .clear,
    ]

    private static func functionArguments(_ value: String, name: String) -> String? {
        let prefix = name + "("
        guard value.hasPrefix(prefix), value.hasSuffix(")") else { return nil }
        let inner = String(value.dropFirst(prefix.count).dropLast())
        guard !inner.isEmpty, !inner.contains("("), !inner.contains(")") else { return nil }
        return inner
    }

    private static func parseHSL(_ inner: String) -> ThemeColor? {
        let slashParts = inner.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard slashParts.count <= 2 else { return nil }
        let parts = slashParts[0]
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)
        guard parts.count == 3 || (parts.count == 4 && slashParts.count == 1) else { return nil }

        var hueString = parts[0].lowercased()
        var turns = 0.0
        if hueString.hasSuffix("deg") {
            hueString = String(hueString.dropLast(3))
        } else if hueString.hasSuffix("turn") {
            hueString = String(hueString.dropLast(4))
            turns = 360
        } else if hueString.hasSuffix("rad") {
            hueString = String(hueString.dropLast(3))
            turns = 180 / .pi
        }
        guard let hueValue = Double(hueString), hueValue.isFinite else { return nil }
        let hue = (hueValue * (turns == 0 ? 1 : turns)).truncatingRemainder(dividingBy: 360)
        let normalizedHue = hue < 0 ? hue + 360 : hue

        guard let saturation = parseUnitInterval(parts[1]),
              let lightness = parseUnitInterval(parts[2]) else { return nil }
        var alpha = 1.0
        if parts.count == 4 {
            guard let parsed = parseAlpha(parts[3]) else { return nil }
            alpha = parsed
        }
        if slashParts.count == 2 {
            guard let parsed = parseAlpha(slashParts[1]) else { return nil }
            alpha = parsed
        }
        return hslToColor(hue: normalizedHue, saturation: saturation, lightness: lightness, alpha: alpha)
    }

    private static func hslToColor(hue: Double, saturation: Double, lightness: Double, alpha: Double) -> ThemeColor {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let segment = hue / 60
        let x = chroma * (1 - abs(segment.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch segment {
        case 0 ..< 1: (chroma, x, 0)
        case 1 ..< 2: (x, chroma, 0)
        case 2 ..< 3: (0, chroma, x)
        case 3 ..< 4: (0, x, chroma)
        case 4 ..< 5: (x, 0, chroma)
        default: (chroma, 0, x)
        }
        let match = lightness - chroma / 2
        return ThemeColor(red: r + match, green: g + match, blue: b + match, alpha: alpha)
    }

    private static func parseBackdrop(_ raw: String) -> (top: ThemeColor, bottom: ThemeColor)? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        if lower.hasPrefix("linear-gradient(") {
            guard value.hasSuffix(")"),
                  let open = value.firstIndex(of: "(") else { return nil }
            let inner = String(value[value.index(after: open)..<value.index(before: value.endIndex)])
            let parts = splitTopLevelCommas(inner).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var colors: [ThemeColor] = []
            for (index, part) in parts.enumerated() {
                if let color = parseColor(part) {
                    colors.append(color)
                } else if index == 0, isGradientDirection(part) {
                    continue
                } else {
                    return nil
                }
            }
            guard colors.count >= 2, let top = colors.first, let bottom = colors.last else { return nil }
            return (top, bottom)
        }
        guard let color = parseColor(value) else { return nil }
        return (color, color)
    }

    private static func splitTopLevelCommas(_ value: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in value {
            if character == "(" {
                depth += 1
            } else if character == ")" {
                depth -= 1
                if depth < 0 { return [] }
            }
            if character == ",", depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        guard depth == 0 else { return [] }
        parts.append(current)
        return parts
    }

    private static func isGradientDirection(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("to ") { return true }
        for unit in ["deg", "turn", "rad", "grad"] where lower.hasSuffix(unit) {
            let number = String(lower.dropLast(unit.count))
            return Double(number)?.isFinite == true
        }
        return false
    }
}

// MARK: - Resolved theme

/// The concrete values every window and control reads from `\.appTheme`.
nonisolated struct AppTheme: Equatable, Sendable {
    static let `default` = AppTheme(
        preset: .liquidGlass,
        accent: .hex("#D0D0D6"),
        backdropTop: .clear,
        backdropBottom: .clear,
        glassDarkness: 0,
        glassTint: nil,
        sidebarTint: nil,
        textContrast: .standard,
        preferredScheme: .system,
    )

    var preset: ThemePreset
    var accent: ThemeColor
    var backdropTop: ThemeColor
    var backdropBottom: ThemeColor
    var glassDarkness: Double
    var glassTint: ThemeColor?
    var sidebarTint: ThemeColor?
    var textContrast: ThemeTextContrast
    var preferredScheme: ThemeSchemePreference

    static func resolve(choice: ThemeChoice, fallbackAccent: ThemeColor, css: String = "") -> AppTheme {
        let palette = choice.preset.palette
        let overrides = ThemeCSSParser.parse(css).overrides

        let accent: ThemeColor
        if let cssAccent = overrides.accent {
            accent = cssAccent
        } else if let custom = choice.customAccent {
            accent = custom
        } else if let paletteAccent = palette.accent {
            accent = paletteAccent
        } else {
            accent = fallbackAccent
        }

        let darkness = min(max(overrides.glassDarkness ?? palette.glassDarkness, 0), 1)
        return AppTheme(
            preset: choice.preset,
            accent: accent,
            backdropTop: overrides.backdropTop ?? palette.backdropTop,
            backdropBottom: overrides.backdropBottom ?? palette.backdropBottom,
            glassDarkness: darkness,
            glassTint: overrides.glassTint ?? palette.glassTint,
            sidebarTint: overrides.sidebarTint ?? palette.sidebarTint,
            textContrast: overrides.textContrast ?? palette.textContrast,
            preferredScheme: palette.preferredScheme,
        )
    }

    func isDarkSurface(for colorScheme: ColorScheme) -> Bool {
        switch preferredScheme {
        case .dark: return true
        case .light: return false
        case .system:
            let top = backdropTop.alpha > 0.15 ? backdropTop : nil
            let bottom = backdropBottom.alpha > 0.15 ? backdropBottom : nil
            guard top != nil || bottom != nil else { return colorScheme == .dark }
            let luminance = ((top ?? bottom)!.luminance + (bottom ?? top)!.luminance) / 2
            return luminance < 0.5
        }
    }

    func primaryTextColor(for colorScheme: ColorScheme) -> Color {
        let dark = isDarkSurface(for: colorScheme)
        return dark
            ? Color.white.opacity(textContrast.primaryOpacity)
            : Color.black.opacity(textContrast.primaryOpacity)
    }

    func secondaryTextColor(for colorScheme: ColorScheme) -> Color {
        let dark = isDarkSurface(for: colorScheme)
        return dark
            ? Color.white.opacity(textContrast.secondaryOpacity)
            : Color.black.opacity(textContrast.secondaryOpacity)
    }
}

@MainActor
extension AppTheme {
    static func resolve(
        choice: ThemeChoice,
        accentChoice: AccentChoice,
        css: String = "",
        colorScheme: ColorScheme,
    ) -> AppTheme {
        resolve(
            choice: choice,
            fallbackAccent: .accent(accentChoice, colorScheme: colorScheme),
            css: css,
        )
    }
}

// MARK: - Environment

private struct AppThemeKey: EnvironmentKey {
    static let defaultValue: AppTheme = .default
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}
