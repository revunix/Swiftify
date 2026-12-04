//
//  DetailHeader.swift
//  Spotifly
//
//  The head of a list's page: its art, title, a line about it, and what can be done with it
//

import SwiftUI

/// The detail header Apple Music gives a playlist or an album: large art beside the title, its
/// description and metadata, and the page's actions, stacked under the art on a narrow page.
struct DetailHeader<Art: View, Metadata: View, Actions: View>: View {
    let title: String
    var description: String?
    @ViewBuilder var art: Art
    @ViewBuilder var metadata: Metadata
    @ViewBuilder var actions: Actions

    /// The side of the art.
    private static var artSize: CGFloat {
        220
    }

    @State private var isNarrow = false

    var body: some View {
        let layout = isNarrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 26))

        layout {
            art
                .frame(width: Self.artSize, height: Self.artSize)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: isNarrow ? 30 : 40, weight: .bold))
                    .lineLimit(2)
                    .padding(.bottom, 6)
                if let description, !description.isEmpty {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.bottom, 8)
                }
                metadata
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    actions
                }
                .padding(.top, 16)
            }
        }
        .padding(.horizontal, isNarrow ? 20 : 32)
        .padding(.top, 12)
        .padding(.bottom, isNarrow ? 18 : 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { isNarrow = $0 }
    }
}

/// Music's action row: a dark round Shuffle, a white Play pill and the page's own round buttons.
struct PlayAndShuffleButtons: View {
    let play: () -> Void
    var shuffle: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    private static let circleSize: CGFloat = 48

    var body: some View {
        if let shuffle {
            Button(action: shuffle) {
                Image(systemName: "shuffle")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: Self.circleSize, height: Self.circleSize)
                    .background(Color.primary.opacity(0.10), in: .circle)
            }
            .buttonStyle(.plain)
            .help("detail.shuffle")
            .accessibilityLabel("detail.shuffle")
        }

        Button(action: play) {
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                    .font(.system(size: 16, weight: .bold))
                Text("detail.play")
                    .font(.headline)
            }
            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            .padding(.horizontal, 24)
            .frame(height: Self.circleSize)
            .background(colorScheme == .dark ? Color.white : Color.black, in: .capsule)
        }
        .buttonStyle(.plain)
        .help("detail.play")
    }
}

/// The header's toggle for whether the page's subject is in the library: a round arrow, or a
/// checkmark once there, which asks the page to confirm the removal.
struct LibraryToggleButton: View {
    let isOn: Bool
    var onTitle: LocalizedStringKey = "detail.in_library"
    var offTitle: LocalizedStringKey = "detail.add_to_library"
    let add: () -> Void
    let confirmRemoval: () -> Void

    var body: some View {
        Button(action: isOn ? confirmRemoval : add) {
            Image(systemName: isOn ? "checkmark" : "arrow.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 48, height: 48)
                .background(Color.primary.opacity(0.10), in: .circle)
        }
        .buttonStyle(.plain)
        .help(isOn ? onTitle : offTitle)
        .accessibilityLabel(isOn ? onTitle : offTitle)
    }
}
