//
//  ThemeTests.swift
//  SwiftifyTests
//
//  The custom theme choice, its built-in palettes, and the custom-property CSS parser.
//

import Foundation
import SwiftUI
@testable import Swiftify
import Testing

@MainActor
struct ThemeTests {
    // MARK: Choice

    @Test func `theme choice round trips through JSON and AppStorage raw value`() throws {
        let choice = ThemeChoice(preset: .sunset, customAccentHex: "#12ab34")
        let data = try JSONEncoder().encode(choice)
        let decoded = try JSONDecoder().decode(ThemeChoice.self, from: data)

        #expect(decoded == choice)
        #expect(decoded.preset == .sunset)
        #expect(decoded.customAccentHex == "#12AB34")

        let fromRaw = try #require(ThemeChoice(rawValue: choice.rawValue))
        #expect(fromRaw == choice)
        #expect(fromRaw.rawValue == choice.rawValue)
    }

    @Test func `theme choice sanitizes malformed accents and bad raw storage`() throws {
        #expect(ThemeChoice(preset: .midnight, customAccentHex: "not-a-colour").customAccentHex == nil)
        #expect(ThemeChoice(preset: .midnight, customAccentHex: "#123").customAccentHex == "#112233")
        #expect(ThemeChoice(rawValue: "not json") == nil)

        let json = Data(#"{"preset":"midnight","customAccentHex":"zzzz"}"#.utf8)
        let decoded = try JSONDecoder().decode(ThemeChoice.self, from: json)
        #expect(decoded.preset == .midnight)
        #expect(decoded.customAccentHex == nil)
        #expect(decoded.customAccent == nil)
        #expect(decoded.sanitized() == decoded)
    }

    // MARK: Palettes

    @Test func `built-in palettes are distinct and span every preset`() {
        let presets = ThemePreset.allCases
        #expect(presets.count == 8)
        #expect(presets.contains(.liquidGlass))
        #expect(presets.contains(.highContrast))

        let backdrops = Set(presets.map(\.palette.backdropTop))
        #expect(backdrops.count == presets.count)

        let accents = Set(presets.compactMap(\.palette.accent))
        #expect(accents.count == presets.count - 1)

        #expect(ThemePreset.liquidGlass.palette.accent == nil)
        #expect(ThemePreset.liquidGlass.palette.backdropTop.isClear)
        #expect(ThemePreset.liquidGlass.palette.glassDarkness == 0)
        #expect(ThemePreset.highContrast.palette.textContrast == .high)
        #expect(ThemePreset.highContrast.palette.preferredScheme == .dark)
        #expect(ThemePreset.midnight.palette.sidebarTint != nil)
    }

    @Test func `accent resolution runs CSS, custom accent, palette, then accent choice`() {
        let fallback = ThemeColor.hex("#123456")

        let liquid = AppTheme.resolve(choice: ThemeChoice(preset: .liquidGlass), fallbackAccent: fallback)
        #expect(liquid.accent == fallback)
        #expect(liquid.preset == .liquidGlass)
        #expect(liquid.backdropTop.isClear)
        #expect(liquid.preferredScheme == .system)

        let midnight = AppTheme.resolve(choice: ThemeChoice(preset: .midnight), fallbackAccent: fallback)
        #expect(midnight.accent == ThemePreset.midnight.palette.accent)
        #expect(midnight.backdropTop == ThemePreset.midnight.palette.backdropTop)

        let custom = AppTheme.resolve(
            choice: ThemeChoice(preset: .midnight, customAccentHex: "#ABCDEF"),
            fallbackAccent: fallback,
        )
        #expect(custom.accent.hexString == "#ABCDEF")

        let css = AppTheme.resolve(
            choice: ThemeChoice(preset: .midnight, customAccentHex: "#ABCDEF"),
            fallbackAccent: fallback,
            css: "--swiftify-accent: #112233;",
        )
        #expect(css.accent.hexString == "#112233")
        #expect(css.backdropTop == ThemePreset.midnight.palette.backdropTop)
        #expect(css.glassDarkness == ThemePreset.midnight.palette.glassDarkness)
    }

    @Test func `resolved accent choice still works under default liquid glass`() {
        let blue = AppTheme.resolve(
            choice: ThemeChoice(preset: .liquidGlass),
            accentChoice: .blue,
            colorScheme: .dark,
        )
        #expect(blue.accent == ThemeColor(red: 0.40, green: 0.62, blue: 0.82))
        #expect(blue.backdropTop.isClear)
        #expect(blue.glassDarkness == 0)

        let neutralDark = AppTheme.resolve(
            choice: ThemeChoice(preset: .liquidGlass),
            accentChoice: .system,
            colorScheme: .dark,
        )
        let neutralLight = AppTheme.resolve(
            choice: ThemeChoice(preset: .liquidGlass),
            accentChoice: .system,
            colorScheme: .light,
        )
        #expect(neutralDark.accent != neutralLight.accent)
    }

    // MARK: CSS parser

    @Test func `CSS parser reads only swiftify custom properties`() {
        let css = """
        /* A comment with --swiftify-accent: #000000; which must not apply. */
        :root {
          --swiftify-accent: #7c8cff;
          --swiftify-backdrop: linear-gradient(180deg, rgb(11, 16, 38), #04060f);
          --swiftify-glass: 40%;
          --swiftify-sidebar: rgba(14, 21, 51, 0.5);
          --swiftify-text-contrast: high !important;
        }
        button { color: red; opacity: 0.5; background: color-mix(in srgb, red, blue); }
        """

        let result = ThemeCSSParser.parse(css)

        #expect(result.isValid)
        #expect(result.appliedCount == 5)
        #expect(result.overrides.accent?.hexString == "#7C8CFF")
        #expect(result.overrides.backdropTop == ThemeColor(hex: "#0B1026"))
        #expect(result.overrides.backdropBottom == ThemeColor(hex: "#04060F"))
        #expect(result.overrides.glassDarkness == 0.4)
        #expect(result.overrides.sidebarTint == ThemeColor(red: 14.0 / 255, green: 21.0 / 255, blue: 51.0 / 255, alpha: 0.5))
        #expect(result.overrides.textContrast == .high)
    }

    @Test func `CSS parser accepts single-colour backdrops, glass tint colours and named colours`() {
        let result = ThemeCSSParser.parse("""
        --swiftify-accent: #f00;
        --swiftify-backdrop: #101820;
        --swiftify-glass: rgba(0, 0, 0, 0.25);
        --swiftify-sidebar: teal;
        """)

        #expect(result.isValid)
        #expect(result.appliedCount == 4)
        #expect(result.overrides.accent?.hexString == "#FF0000")
        #expect(result.overrides.backdropTop == ThemeColor(hex: "#101820"))
        #expect(result.overrides.backdropBottom == ThemeColor(hex: "#101820"))
        #expect(result.overrides.glassTint == ThemeColor(red: 0, green: 0, blue: 0, alpha: 0.25))
        #expect(result.overrides.glassDarkness == nil)
        #expect(result.overrides.sidebarTint == ThemeColor(hex: "#008080"))
    }

    @Test func `CSS colour parser handles hex, rgb, hsl and names`() {
        #expect(ThemeCSSParser.parseColor("#abc") == ThemeColor(red: 170.0 / 255, green: 187.0 / 255, blue: 204.0 / 255))
        #expect(ThemeCSSParser.parseColor("rgb(255 0 0 / 50%)") == ThemeColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        #expect(ThemeCSSParser.parseColor("hsl(120, 100%, 50%)") == ThemeColor(red: 0, green: 1, blue: 0))
        #expect(ThemeCSSParser.parseColor("transparent") == .clear)
        #expect(ThemeCSSParser.parseColor("rebeccapurple") == nil)
        #expect(ThemeCSSParser.parseColor("rgb(999, 0, 0)") == nil)
        #expect(ThemeCSSParser.parseColor("hsl(120, 100%, 50%, 2)") == nil)
    }

    @Test func `CSS parser reports invalid values without losing valid ones`() {
        let result = ThemeCSSParser.parse("""
        --swiftify-accent: notacolor;
        --swiftify-glass: 200%;
        --swiftify-sidebar: #xyz;
        --swiftify-backdrop: linear-gradient(#fff, banana);
        --swiftify-unknown: #fff;
        --swiftify-accent: #123456;
        --swiftify-glass: 0.7;
        """)

        #expect(result.appliedCount == 2)
        #expect(result.overrides.accent?.hexString == "#123456")
        #expect(result.overrides.glassDarkness == 0.7)
        #expect(result.overrides.sidebarTint == nil)
        #expect(result.overrides.backdropTop == nil)
        #expect(result.issues.contains(.invalidValue(property: "--swiftify-accent")))
        #expect(result.issues.contains(.invalidValue(property: "--swiftify-glass")))
        #expect(result.issues.contains(.invalidValue(property: "--swiftify-sidebar")))
        #expect(result.issues.contains(.invalidValue(property: "--swiftify-backdrop")))
        #expect(result.issues.contains(.invalidValue(property: "--swiftify-unknown")))
        #expect(!result.isValid)
    }

    @Test(arguments: [
        "--swiftify-accent: #fff; background: url(https://example.com/a.png);",
        "@import \"evil.css\"; --swiftify-accent: #fff;",
        "--swiftify-accent: expression(alert(1));",
        "--swiftify-sidebar: javascript:alert(1);",
        "<script>alert(1)</script> --swiftify-accent: #fff;",
        "--swiftify-backdrop: http://example.com/theme.css;",
    ])
    func `CSS parser rejects scripts, URLs and imports whole`(css: String) {
        let result = ThemeCSSParser.parse(css)

        #expect(result.overrides.isEmpty)
        #expect(result.appliedCount == 0)
        #expect(result.issues == [.unsafeContent])
        #expect(!result.isValid)
    }

    @Test func `CSS parser rejects overlong and unterminated input`() {
        let overlong = String(repeating: "--swiftify-accent: #fff;\n", count: 1000)
        let tooLong = ThemeCSSParser.parse(overlong)
        #expect(tooLong.overrides.isEmpty)
        #expect(tooLong.issues == [.tooLong])

        let unterminated = ThemeCSSParser.parse("--swiftify-accent: #fff; /* open")
        #expect(unterminated.overrides.isEmpty)
        #expect(unterminated.issues == [.unterminatedComment])
    }

    @Test func `empty CSS changes nothing and defaults are liquid glass`() {
        let defaults = ThemeCSSParseResult()
        #expect(defaults.isValid)
        #expect(defaults.overrides.isEmpty)
        #expect(defaults.appliedCount == 0)

        let empty = ThemeCSSParser.parse("  \n\t ")
        #expect(empty == defaults)

        let theme = AppTheme.resolve(choice: .defaultChoice, fallbackAccent: .hex("#445566"))
        #expect(theme.preset == .liquidGlass)
        #expect(theme.accent.hexString == "#445566")
        #expect(theme.backdropTop.isClear)
        #expect(theme.backdropBottom.isClear)
        #expect(theme.glassDarkness == 0)
        #expect(theme.glassTint == nil)
        #expect(theme.sidebarTint == nil)
        #expect(theme.textContrast == .standard)
        #expect(theme.preferredScheme == .system)
    }

    @Test func `CSS overrides resolve into the environment theme and invalid CSS leaves the palette`() {
        let css = """
        --swiftify-accent: #112233;
        --swiftify-backdrop: #010203;
        --swiftify-glass: 0.1;
        --swiftify-sidebar: #445566;
        --swiftify-text-contrast: elevated;
        """
        let forest = AppTheme.resolve(
            choice: ThemeChoice(preset: .forest),
            fallbackAccent: .hex("#999999"),
            css: css,
        )
        #expect(forest.accent.hexString == "#112233")
        #expect(forest.backdropTop == ThemeColor(hex: "#010203"))
        #expect(forest.backdropBottom == ThemeColor(hex: "#010203"))
        #expect(forest.glassDarkness == 0.1)
        #expect(forest.sidebarTint == ThemeColor(hex: "#445566"))
        #expect(forest.textContrast == .elevated)
        #expect(forest.preferredScheme == .system)

        let rejected = AppTheme.resolve(
            choice: ThemeChoice(preset: .forest),
            fallbackAccent: .hex("#999999"),
            css: "--swiftify-accent: #ffffff; background: url(https://example.com);",
        )
        let plain = AppTheme.resolve(choice: ThemeChoice(preset: .forest), fallbackAccent: .hex("#999999"))
        #expect(rejected == plain)
    }
}
