//
//  CoverPalette.swift
//  Swiftify
//
//  The colour a page takes from its cover, as Apple Music's playlist and album pages do.
//

import AppKit
import ImageIO
import SwiftUI

@MainActor
enum CoverPalette {
    /// Extracted once per artwork url, so redrawing a page — or opening another with the same
    /// cover — does not decode the image again.
    private static var cache: [URL: Color] = [:]

    /// The colour already read for a cover, without waiting for the image: a page opened again —
    /// or a playlist's row beside it — takes the colour it had, not a neutral page for a beat.
    static func cachedTint(for images: ImageSet, points: CGFloat = 240) -> Color? {
        guard let url = images.url(for: points) else { return nil }
        return cache[url]
    }

    static func tint(for images: ImageSet, points: CGFloat = 240) async -> Color? {
        guard let url = images.url(for: points) else { return nil }
        if let cached = cache[url] {
            return cached
        }

        let session = await ProxySession.currentSession()
        guard let data = try? await session.data(from: url).0,
              let colour = dominantColour(in: data)
        else {
            return nil
        }

        cache[url] = colour
        return colour
    }

    /// The average of the thumbnail's more saturated pixels: a cover is rarely one colour, and a
    /// plain average is grey whenever it holds two opposing hues.
    private nonisolated static func dominantColour(in data: Data) -> Color? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 32,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
              )
        else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var totalWeight = 0.0

        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[index]) / 255
            let g = Double(pixels[index + 1]) / 255
            let b = Double(pixels[index + 2]) / 255
            let saturation = max(r, g, b) - min(r, g, b)
            // Every pixel counts a little; the saturated ones decide the hue.
            let weight = 0.08 + saturation * saturation

            red += r * weight
            green += g * weight
            blue += b * weight
            totalWeight += weight
        }

        guard totalWeight > 0 else { return nil }

        // Deepened, so the white title and secondary labels stay readable over it in dark mode.
        let depth = 0.55
        return Color(
            .sRGB,
            red: red / totalWeight * depth,
            green: green / totalWeight * depth,
            blue: blue / totalWeight * depth,
            opacity: 1,
        )
    }
}

extension View {
    /// The page's backdrop: its cover's colour behind the header, fading into the window's
    /// glass down the list.
    func coverBackdrop(_ images: ImageSet, intensity: Double = 1) -> some View {
        modifier(CoverBackdrop(images: images, intensity: intensity))
    }

    /// The drawer's backdrop: the panel's material with the cover's colour breathed over the top,
    /// rather than an opaque block of it.
    func drawerBackdrop(_ images: ImageSet?) -> some View {
        modifier(DrawerBackdrop(images: images))
    }
}

private struct DrawerBackdrop: ViewModifier {
    let images: ImageSet?

    @State private var tint: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appAccent) private var accent

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)

                    LinearGradient(
                        colors: [
                            (tint ?? accent).opacity(colorScheme == .dark ? 0.45 : 0.18),
                            .clear,
                        ],
                        startPoint: .top,
                        endPoint: .bottom,
                    )
                }
                .ignoresSafeArea()
            }
            .task(id: images) {
                guard let images else {
                    tint = nil
                    return
                }
                tint = await CoverPalette.tint(for: images)
            }
    }
}

/// The colour of the page on screen, passed up to the window so the sidebar can take it as well.
/// A page without a cover emits nothing, so the sidebar goes back to the window's glass.
struct PageTintKey: PreferenceKey {
    static let defaultValue: Color? = nil

    static func reduce(value: inout Color?, nextValue: () -> Color?) {
        value = nextValue() ?? value
    }
}

private struct CoverBackdrop: ViewModifier {
    let images: ImageSet
    var intensity: Double = 1

    @State private var tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    /// The colour the page takes, before the cover has been read again: the one its url already
    /// gave, so a page opened a second time is tinted on its first frame.
    private var colour: Color? {
        tint ?? CoverPalette.cachedTint(for: images)
    }

    func body(content: Content) -> some View {
        content
            .background {
                LinearGradient(
                    stops: [
                        .init(
                            color: colour.colour(strength: (colorScheme == .dark ? 0.85 : 0.30) * intensity),
                            location: 0,
                        ),
                        .init(
                            color: colour.colour(strength: (colorScheme == .dark ? 0.45 : 0.16) * intensity),
                            location: 0.55,
                        ),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom,
                )
                .ignoresSafeArea()
                // The same fade as the sidebar's backdrop, which takes this colour: without it the
                // page switched at once and the sidebar followed a beat later.
                .animation(.smooth(duration: 0.3), value: colour)
            }
            .task(id: images) {
                tint = await CoverPalette.tint(for: images)
            }
            .preference(key: PageTintKey.self, value: colour)
    }
}

/// The sidebar's backdrop: the page's cover colour, with the same fade as the page's own backdrop,
/// so the two columns read as one surface.
struct SidebarBackdrop: View {
    let tint: Color?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: tint.colour(strength: colorScheme == .dark ? 0.85 : 0.30), location: 0),
                .init(color: tint.colour(strength: colorScheme == .dark ? 0.45 : 0.16), location: 0.55),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom,
        )
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.3), value: tint)
    }
}

private extension Optional where Wrapped == Color {
    /// The tint at an opacity, or nothing while it is still being read.
    func colour(strength: Double) -> Color {
        map { $0.opacity(strength) } ?? .clear
    }
}
