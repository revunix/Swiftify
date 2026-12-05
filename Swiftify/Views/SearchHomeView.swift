//
//  SearchHomeView.swift
//  Swiftify
//
//  The search page before a search: what was opened out of one, and — while the field is being
//  typed into — the entries that match what it holds.
//

import SwiftUI

/// The search page with no query submitted: the pages opened out of earlier searches, as rows,
/// and suggestions drawn from the store as soon as the field has something in it.
///
/// **The draft, not a query.** Nothing is asked of Spotify until a search is submitted; the
/// suggestions are the entries the app already holds, matched by name, so a playlist opened from
/// search is one click away before any request.
struct SearchHomeView: View {
    @Environment(SearchService.self) private var searchService
    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(AppStore.self) private var store

    @State private var recents = RecentSearchStore.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                recentSection
            }
            .padding(.bottom, 24)
        }
        .playerBarClearance()
        .onAppear {
            focusToolbarSearchField()
        }
    }

    // MARK: - Reopening a search

    private var recentSection: some View {
        Group {
            if recents.entries.isEmpty {
                ContentUnavailableView(
                    "search.no_recent",
                    systemImage: "magnifyingglass",
                    description: Text("search.no_recent_description"),
                )
                .padding(.top, 40)
            } else {
                SectionHeader(title: Text("search.recent")) {
                    Button("search.clear_recent") {
                        recents.clear()
                    }
                    .buttonStyle(.link)
                }

                VStack(spacing: 0) {
                    ForEach(recents.entries) { entry in
                        entryRow(name: entry.name, subtitle: entry.subtitle, imageURL: entry.imageURL, circular: entry.kind == .artist) {
                            open(entry)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Rows

    private func entryRow(
        name: String,
        subtitle: String?,
        imageURL: URL?,
        circular: Bool,
        action: @escaping () -> Void,
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                artwork(imageURL, circular: circular)

                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func artwork(_ url: URL?, circular: Bool) -> some View {
        let shape = circular ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 4))
        if let url {
            RetryingAsyncImage(url: url, displayPoints: 40) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    shape.fill(.quaternary)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(shape)
        } else {
            shape
                .fill(.quaternary)
                .frame(width: 40, height: 40)
        }
    }

    // MARK: - Opening

    private func open(_ entry: RecentSearchStore.Entry) {
        switch entry.kind {
        case .playlist: navigationCoordinator.navigateToPlaylistSection(playlistId: entry.id)
        case .album: navigationCoordinator.navigateToAlbumSection(albumId: entry.id)
        case .artist: navigationCoordinator.navigateToArtistSection(artistId: entry.id)
        }
    }
}
