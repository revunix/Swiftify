//
//  SettingsComponents.swift
//  Swiftify
//
//  The settings' shared look, as OrangeFlix's: a page is a column of titled cards, each on its
//  own surface with rows separated by hairlines.
//

import AppKit
import SwiftUI

/// The scrolling column every settings page is built from.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                content
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 32)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }
}

/// A titled card: a small uppercase heading, an optional trailing accessory, its rows on a
/// raised surface, and a footnote beneath.
struct SettingsSection<Accessory: View, Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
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

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    /// A card that reads as raised on the page in both appearances: white in light, a lift
    /// off the window in dark, where `.controlBackgroundColor` is the window's own colour.
    private var cardFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(spacing: 8) {
                    Text(title)
                        .textCase(.uppercase)
                        .font(.system(size: 11, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                    accessory
                }
                .padding(.horizontal, 2)
            }

            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardFill, in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.09), lineWidth: 1) }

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
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(Text(title))
        }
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
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

/// A card that offers one of a few choices, as the appearance modes: a preview over its name.
struct SettingsChoiceCard<Preview: View>: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var preview: Preview

    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            .padding(7)
            .frame(maxWidth: .infinity)
            .background {
                shape.fill(
                    isSelected
                        ? AnyShapeStyle(Color.accentColor.opacity(0.12))
                        : AnyShapeStyle(Color.primary.opacity(isHovering ? 0.06 : 0.035)),
                )
            }
            .overlay {
                shape.strokeBorder(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.09),
                    lineWidth: isSelected ? 1.75 : 1,
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The sidebar's squircle badge: a top-down gradient with a lit rim, as the system's settings
/// use, carrying the area's symbol in white.
struct SettingsSquircleBadge: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22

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
            Image(systemName: symbol)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.16), radius: 1, y: 0.5)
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
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2.5) {
                    ForEach(0 ..< 3, id: \.self) { _ in
                        Circle().fill(inkStrong)
                            .frame(width: 3, height: 3)
                    }
                }
                Capsule().fill(Color.accentColor.opacity(0.85))
                    .frame(width: 16, height: 3)
                ForEach(0 ..< 2, id: \.self) { _ in
                    Capsule().fill(ink)
                        .frame(width: 12, height: 2.5)
                }
            }
            .padding(6)
            .frame(width: 32)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(sidebar)

            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(ink).frame(width: 30, height: 3.5)
                Capsule().fill(ink.opacity(0.7)).frame(height: 2.5)
                Capsule().fill(ink.opacity(0.7)).frame(width: 34, height: 2.5)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    Capsule().fill(Color.accentColor.opacity(0.85)).frame(width: 18, height: 5.5)
                    Capsule().fill(ink.opacity(0.7)).frame(width: 13, height: 5.5)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(window)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(inkStrong, lineWidth: 0.75)
        }
    }
}
