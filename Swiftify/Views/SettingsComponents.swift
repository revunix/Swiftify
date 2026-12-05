//
//  SettingsComponents.swift
//  Swiftify
//
//  The settings' shared look: a quiet sidebar on the left, and on the right a column of
//  titled cards whose rows carry a title, an explanation and their value or control.
//

import AppKit
import SwiftUI

/// The measurements every settings view shares, so the window reads as one piece.
enum SettingsStyle {
    static let sidebarWidth: CGFloat = 232
    static let pageWidth: CGFloat = 720
    static let pageInset: CGFloat = 26
    static let cardRadius: CGFloat = 11
    static let rowInset: CGFloat = 14
}

/// The scrolling column every settings page is built from.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            // One container for the cards, so their glass samples the same backdrop and their
            // edges refract each other rather than each card inventing its own material.
            GlassEffectContainer(spacing: 22) {
                VStack(alignment: .leading, spacing: 22) {
                    content
                }
                .padding(.horizontal, SettingsStyle.pageInset)
                .padding(.top, 12)
                .padding(.bottom, 30)
                .frame(maxWidth: SettingsStyle.pageWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
    }
}

/// A titled card: a small heading, an optional trailing accessory, its rows on a raised
/// surface, and a footnote beneath.
struct SettingsSection<Accessory: View, Content: View>: View {
    var title: LocalizedStringKey?
    var footer: LocalizedStringKey?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(
        _ title: LocalizedStringKey? = nil,
        footer: LocalizedStringKey? = nil,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() },
        @ViewBuilder content: () -> Content,
    ) {
        self.title = title
        self.footer = footer
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.92))
                    Spacer(minLength: 0)
                    accessory
                }
                .padding(.horizontal, 3)
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: SettingsStyle.cardRadius)

            if let footer {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A hairline between two rows of a card, inset as the system's settings inset their rules.
struct SettingsDivider: View {
    var body: some View {
        Divider()
            .padding(.leading, SettingsStyle.rowInset)
    }
}

/// A named setting with an optional explanation and its control on the trailing edge.
struct SettingsRow<Trailing: View>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @ViewBuilder var trailing: Trailing

    init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                labels
                Spacer(minLength: 12)
                trailing
            }
            VStack(alignment: .leading, spacing: 8) {
                labels
                trailing
            }
        }
        .padding(.horizontal, SettingsStyle.rowInset)
        .padding(.vertical, 9)
        .frame(minHeight: 42)
        .contentShape(.rect)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A switch row inside a `SettingsSection`.
struct SettingsToggleRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title, subtitle: subtitle) {
            Toggle(isOn: $isOn) {
                EmptyView()
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .accessibilityLabel(Text(title))
        }
    }
}

/// A row with a menu on its trailing edge, shown as its current value and the system's small
/// up-down chevrons rather than a bordered pop-up button.
struct SettingsMenuRow<Value: Hashable>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    let options: [Value]
    let optionTitle: (Value) -> LocalizedStringKey
    @Binding var selection: Value

    var body: some View {
        SettingsRow(title, subtitle: subtitle) {
            Menu {
                ForEach(options, id: \.self) { option in
                    Button {
                        selection = option
                    } label: {
                        if option == selection {
                            Label(optionTitle(option), systemImage: "checkmark")
                        } else {
                            Text(optionTitle(option))
                        }
                    }
                }
            } label: {
                SettingsMenuLabel(title: optionTitle(selection))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }
}

/// The trailing label of a `SettingsMenuRow`.
struct SettingsMenuLabel: View {
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .contentShape(.rect)
    }
}

/// A small colored label, as OrangeFlix's `BrandPill`: a version, a licence, a state.
struct SettingsPill: View {
    private let label: Text
    private let color: Color

    init(text: LocalizedStringKey, color: Color = Color(nsColor: .secondaryLabelColor)) {
        label = Text(text)
        self.color = color
    }

    init(verbatim: String, color: Color = Color(nsColor: .secondaryLabelColor)) {
        label = Text(verbatim: verbatim)
        self.color = color
    }

    var body: some View {
        label
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

/// A shortcut's keys, as a keycap rather than running text.
struct SettingsKeycap: View {
    let glyphs: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Text(verbatim: glyphs)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.055), in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
            .fixedSize()
    }
}

/// A card that offers one of a few choices, as the appearance modes: a small window preview
/// over its name, the chosen one ringed in the accent.
struct SettingsChoiceCard<Preview: View>: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var preview: Preview

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            VStack(spacing: 5) {
                preview
                    .frame(width: 64, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(3)
                    .glassEffect(.regular.interactive(), in: shape)
                    .overlay {
                        shape.strokeBorder(
                            isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.09)),
                            lineWidth: isSelected ? 1.5 : 1,
                        )
                    }
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The sidebar's squircle badge: a top-down gradient with a lit rim, as the system's settings
/// use, carrying the area's symbol in white.
struct SettingsSquircleBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: (size * 0.27).rounded(.toNearestOrEven), style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [color, color.opacity(0.72)], startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.32), .white.opacity(0.06)],
                    startPoint: .top,
                    endPoint: .bottom,
                ),
                lineWidth: 0.75,
            )
            // A filled glyph set at half the badge's side reads as too heavy in a box this small,
            // and the wide symbols — a disc, a speaker pair — ran into the rim: `.medium` and a
            // little more room keep every symbol a shape inside the badge rather than a stamp.
            Image(systemName: symbol)
                .font(.system(size: (size * 0.5).rounded(), weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A sketch of the app's window in one appearance, for the appearance choice cards: a sidebar
/// beside content, in the mode's own colours. Automatic runs light into dark.
struct AppearanceWindowPreview: View {
    let mode: AppearanceMode

    private var isDark: Bool {
        mode == .dark
    }

    private var window: AnyShapeStyle {
        switch mode {
        case .system:
            AnyShapeStyle(LinearGradient(
                colors: [Color(white: 0.98), Color(white: 0.12)],
                startPoint: .leading,
                endPoint: .trailing,
            ))
        case .light: AnyShapeStyle(Color(white: 0.98))
        case .dark: AnyShapeStyle(Color(white: 0.12))
        }
    }

    private var sidebar: AnyShapeStyle {
        switch mode {
        case .system:
            AnyShapeStyle(LinearGradient(
                colors: [Color(white: 0.90), Color(white: 0.17)],
                startPoint: .leading,
                endPoint: .trailing,
            ))
        case .light: AnyShapeStyle(Color(white: 0.90))
        case .dark: AnyShapeStyle(Color(white: 0.17))
        }
    }

    private var ink: Color {
        isDark ? .white.opacity(0.30) : .black.opacity(0.16)
    }

    /// The darker ink of the traffic lights and the window's edge.
    private var inkStrong: Color {
        isDark ? .white.opacity(0.55) : .black.opacity(0.28)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) {
                    ForEach(0 ..< 3, id: \.self) { _ in
                        Circle().fill(inkStrong)
                            .frame(width: 2.5, height: 2.5)
                    }
                }
                Capsule().fill(.tint.opacity(0.85))
                    .frame(width: 12, height: 2.5)
                ForEach(0 ..< 2, id: \.self) { _ in
                    Capsule().fill(ink)
                        .frame(width: 9, height: 2)
                }
            }
            .padding(5)
            .frame(width: 24)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(sidebar)

            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(ink).frame(width: 24, height: 3)
                Capsule().fill(ink.opacity(0.7)).frame(height: 2)
                Capsule().fill(ink.opacity(0.7)).frame(width: 26, height: 2)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    Capsule().fill(.tint.opacity(0.85)).frame(width: 14, height: 4.5)
                    Capsule().fill(ink.opacity(0.7)).frame(width: 10, height: 4.5)
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(window)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(inkStrong, lineWidth: 0.75)
        }
    }
}
