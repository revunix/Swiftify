//
//  HeroBand.swift
//  Swiftify
//
//  A page's band at the top: content over a gradient read from one cover
//

import SwiftUI

/// The rounded band a page leads with, tinted from a cover and otherwise the window's own fill.
/// A page carries at most one, and it holds the page's primary controls or its subject.
struct HeroBand<Content: View>: View {
    /// The artwork the tint is read from; nil leaves the plain fill.
    let tintSource: ImageSet?
    @ViewBuilder var content: Content

    @State private var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                Rectangle().fill(.quaternary)
                if let tint {
                    LinearGradient(
                        colors: [tint.opacity(0.55), tint.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing,
                    )
                }
            }
        )
        .clipShape(.rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .task(id: tintSource) {
            if let tintSource {
                tint = await CoverPalette.tint(for: tintSource, points: 220)
            } else {
                tint = nil
            }
        }
    }
}
