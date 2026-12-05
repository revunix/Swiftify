//
//  SectionHeader.swift
//  Swiftify
//
//  A page section's title and the row of cards under it, as the start page and search draw them
//

import SwiftUI

/// A section's title on the page's 28 pt inset, with an optional control on its right, such as a
/// range picker or "Alle anzeigen".
struct SectionHeader<Trailing: View>: View {
    let title: Text
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            title
                .font(.title2.bold())
            Spacer()
            trailing
        }
        .padding(.horizontal, 28)
        .padding(.top, 24)
        .padding(.bottom, 10)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: Text) {
        self.title = title
        trailing = EmptyView()
    }
}

/// A wrapping grid of cards at least 150 pt wide, 16 pt apart, on the page's 28 pt inset.
struct CardGrid<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)], spacing: 18) {
            content
        }
        .padding(.horizontal, 28)
    }
}

/// A horizontal row of cards, 16 pt apart, on the page's 28 pt inset, with an arrow at either
/// end that moves it on by a page — Music's own shelves have them, and a row of covers otherwise
/// shows nothing of what is past its edge.
struct CardRow<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @ViewBuilder var content: (Item) -> Content

    /// How many cards one arrow moves: a page is about what a wide window shows.
    private static var pageSize: Int {
        4
    }

    /// The card the row starts at, which is what the arrows page from.
    @State private var first: Int?

    init(items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(items) { item in
                        content(item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 28)
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .leading) {
                arrow(backward: true, proxy)
            }
            .overlay(alignment: .trailing) {
                arrow(backward: false, proxy)
            }
        }
    }

    private func arrow(backward: Bool, _ proxy: ScrollViewProxy) -> some View {
        let start = first ?? 0
        let disabled = if backward {
            start == 0
        } else {
            start >= items.count - 1
        }

        return Button {
            let next = min(max(start + (backward ? -Self.pageSize : Self.pageSize), 0), items.count - 1)
            guard next != start else { return }
            first = next
            withAnimation(.smooth(duration: 0.3)) {
                proxy.scrollTo(items[next].id, anchor: .leading)
            }
        } label: {
            Image(systemName: backward ? "chevron.left" : "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: .circle)
                .overlay { Circle().strokeBorder(.separator, lineWidth: 0.5) }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .opacity(disabled ? 0 : 1)
        .disabled(disabled)
        .accessibilityLabel(backward ? Text("shelf.backward") : Text("shelf.forward"))
    }
}
