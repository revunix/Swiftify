//
//  WindowGlass.swift
//  Swiftify
//
//  The window's Liquid Glass: the system's behind-window material, and the chrome the app's
//  hidden-titlebar windows share.
//

import AppKit
import SwiftUI

/// The settings the window glass reads, shared by the surface and the Appearance pane.
enum WindowGlassStyle {
    static let transparencyKey = "windowGlassTransparency"
    /// What the glass opens at: the look the app was designed with, still clearly translucent.
    static let defaultTransparency = 0.8
}

/// The accent chosen in Settings, for the custom surfaces that need a concrete colour — a
/// glass tint, a gradient — where SwiftUI's `.tint` shape style cannot go.
private struct AppAccentKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}

/// The surface every window sits on: the system's frosted material, behind the window, so a
/// translucent page reads the desktop rather than a painted grey.
struct WindowGlassBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// True black is a painted surface, not a glass one: the setting asks for black instead of
    /// the dark material, so it wins over the transparency slider.
    @AppStorage("trueBlackBackground") private var trueBlack = false
    /// 0 paints the window opaque, 1 leaves the material at its clearest.
    @AppStorage(WindowGlassStyle.transparencyKey) private var transparency = WindowGlassStyle.defaultTransparency

    private var clarity: Double {
        min(max(transparency, 0), 1)
    }

    /// Increase Contrast strengthens the scrim and the theme's glass tint so controls sit on a
    /// calmer surface.
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    var body: some View {
        ZStack {
            if reduceTransparency {
                // Reduce Transparency: no material, an opaque window instead, still tinted by
                // the chosen theme.
                if trueBlack, colorScheme == .dark {
                    Color.black
                } else {
                    Color(nsColor: .windowBackgroundColor)
                }
            } else if trueBlack, colorScheme == .dark {
                Color.black
            } else {
                BehindWindowMaterial()

                // The scrim is the transparency setting: more of the window colour as it is
                // lowered, so at 0 the window is a solid surface and at 1 only the material
                // remains.
                Color(nsColor: .windowBackgroundColor)
                    .opacity(min(1, (1 - clarity) * 0.95 + (increaseContrast ? 0.35 : 0)))

                // A tint, not a fill: dark mode still needs the window to be darker than the
                // desktop, but the material's blur and light stay underneath it.
                if colorScheme == .dark {
                    Color.black.opacity(0.16 * (0.4 + 0.6 * clarity) + (increaseContrast ? 0.12 : 0))
                }
            }

            themeOverlay
        }
        .ignoresSafeArea()
    }

    /// The theme's own colour on top of the material: a tint or gradient, an optional glass
    /// tint, and the darkness the material is asked to carry.
    @ViewBuilder
    private var themeOverlay: some View {
        if !theme.backdropTop.isClear || !theme.backdropBottom.isClear {
            LinearGradient(
                colors: [theme.backdropTop.color, theme.backdropBottom.color],
                startPoint: .top,
                endPoint: .bottom,
            )
        }
        if let tint = theme.glassTint {
            tint.color
        }
        if theme.glassDarkness > 0 {
            Color.black.opacity(min(1, theme.glassDarkness * (increaseContrast ? 0.55 : 0.42)))
        }
    }
}

private struct BehindWindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Gives a window the design's chrome: no title text, the traffic lights over the content, the
/// full-size content view, and a clear window colour so `WindowGlassBackground` can show.
struct WindowChromeConfigurator: NSViewRepresentable {
    /// Settings windows can be moved from their background; the main window's content has its
    /// own drag gestures, so it is left alone there.
    var isMovableByBackground = false

    func makeNSView(context: Context) -> NSView {
        ChromeView(isMovableByBackground: isMovableByBackground)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ChromeView)?.isMovableByBackground = isMovableByBackground
        nsView.window?.isMovableByWindowBackground = isMovableByBackground
    }
}

private final class ChromeView: NSView {
    var isMovableByBackground: Bool

    init(isMovableByBackground: Bool) {
        self.isMovableByBackground = isMovableByBackground
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = isMovableByBackground
    }
}

/// A custom card surface with the settings' glass recipe, for the pages that used to paint a
/// flat fill: the system's glass, a hairline edge, and an optional tint where colour means
/// something such as the active Connect device.
struct GlassCard: ViewModifier {
    var cornerRadius: CGFloat = 14
    var tint: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var theme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    /// The caller's tint where colour means something; otherwise the settings' cards use their
    /// slight darkening, deepened by the theme's glass darkness and Increase Contrast, so a card
    /// sits just above the window instead of turning grey.
    private var glassTint: Color? {
        if let tint {
            return tint
        }
        let base = colorScheme == .dark ? 0.14 : 0
        let themed = base + theme.glassDarkness * (colorScheme == .dark ? 0.26 : 0.18)
        let opacity = min(themed + (increaseContrast ? 0.10 : 0), 0.6)
        return opacity > 0 ? .black.opacity(opacity) : nil
    }

    func body(content: Content) -> some View {
        let border = colorScheme == .dark
            ? Color.white.opacity(increaseContrast ? 0.34 : 0.10)
            : Color.black.opacity(increaseContrast ? 0.28 : 0.08)
        content
            .clipShape(shape)
            .glassEffect(glassTint.map { .regular.tint($0) } ?? .regular, in: shape)
            .overlay {
                shape.strokeBorder(border, lineWidth: increaseContrast ? 1 : 0.5)
            }
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 14, tint: Color? = nil) -> some View {
        modifier(GlassCard(cornerRadius: cornerRadius, tint: tint))
    }
}
