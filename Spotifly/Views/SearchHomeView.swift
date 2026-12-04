//
//  SearchHomeView.swift
//  Spotifly
//
//  The search page before a search: recent searches.
//

import SwiftUI

/// The search page with nothing typed: the searches made last, as cards that run again on a
/// click, kept on this Mac only. The toolbar's field takes the focus as it opens.
struct SearchHomeView: View {
    @Environment(SearchService.self) private var searchService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    private static let columns = [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if searchService.recentSearches.isEmpty {
                    ContentUnavailableView(
                        "search.no_recent",
                        systemImage: "magnifyingglass",
                        description: Text("search.no_recent_description"),
                    )
                    .padding(.top, 40)
                } else {
                    SectionHeader(title: Text("search.recent")) {
                        Button("search.clear_recent") {
                            searchService.clearRecentSearches()
                        }
                        .buttonStyle(.link)
                    }

                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
                        ForEach(searchService.recentSearches, id: \.self) { query in
                            recentCard(query)
                        }
                    }
                    .padding(.horizontal, 28)

                    Text("search.recent_footer")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 28)
                        .padding(.top, 12)
                }
            }
            .padding(.bottom, 24)
        }
        .playerBarClearance()
        .onAppear {
            focusToolbarSearchField()
        }
    }

    private func recentCard(_ query: String) -> some View {
        HStack(spacing: 8) {
            Button {
                Task {
                    await searchService.search(query: query)
                    navigationCoordinator.navigateToSearchResults(query: query)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    Text(verbatim: query)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                searchService.removeRecentSearch(query)
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .named("search.remove_recent")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 10))
    }
}
