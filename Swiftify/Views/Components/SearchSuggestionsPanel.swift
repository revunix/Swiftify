//
//  SearchSuggestionsPanel.swift
//  Swiftify
//
//  What hangs under the toolbar's search field while it is being typed into: Spotify's own
//  results for the words so far, a few of each kind.
//

import SwiftUI

/// The panel under the search field. It asks Spotify, not the library: the words are a search,
/// and what comes back is what the results page would show for them.
struct SearchSuggestionsPanel: View {
    let query: String
    let dismiss: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(NavigationCoordinator.self) private var navigationCoordinator

    private var results: SearchResults? {
        store.searchResults(for: query)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                navigationCoordinator.navigateToSearchResults(query: query)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .frame(width: 20, alignment: .center)
                    Text("search.for_query \(query)")
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if let results, !rows(results).isEmpty {
                Divider().padding(.vertical, 4)

                ForEach(rows(results)) { row in
                    Button {
                        open(row)
                    } label: {
                        HStack(spacing: 10) {
                            artwork(row)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.name)
                                    .lineLimit(1)
                                Text(row.subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 5)
                        .padding(.horizontal, 8)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(6)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }

    // MARK: - Rows

    private struct SuggestionRow: Identifiable {
        let selection: Selection
        let name: String
        let subtitle: String
        let imageURL: URL?
        var circular = false

        var id: String {
            String(describing: selection)
        }
    }

    /// A few of each kind, artists and playlists first — the order the results page leads with.
    private func rows(_ results: SearchResults) -> [SuggestionRow] {
        var rows: [SuggestionRow] = []

        rows += results.artistIds.prefix(3).compactMap { store.artists[$0] }.map {
            .init(
                selection: .artist(id: $0.id),
                name: $0.name,
                subtitle: String(localized: "search.scope.artists"),
                imageURL: $0.images.mediumURL,
                circular: true,
            )
        }

        rows += results.playlistIds.prefix(3).compactMap { store.playlists[$0] }.map {
            .init(
                selection: .playlist(id: $0.id),
                name: $0.name,
                subtitle: String(localized: "search.scope.playlists"),
                imageURL: $0.images.mediumURL,
            )
        }

        rows += results.albumIds.prefix(3).compactMap { store.albums[$0] }.map {
            .init(
                selection: .album(id: $0.id),
                name: $0.name,
                subtitle: $0.artistName,
                imageURL: $0.images.mediumURL,
            )
        }

        return rows
    }

    @ViewBuilder
    private func artwork(_ row: SuggestionRow) -> some View {
        let shape = row.circular ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 4))
        if let url = row.imageURL {
            RetryingAsyncImage(url: url, displayPoints: 28) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    shape.fill(.quaternary)
                }
            }
            .frame(width: 28, height: 28)
            .clipShape(shape)
        } else {
            shape.fill(.quaternary).frame(width: 28, height: 28)
        }
    }

    private func open(_ row: SuggestionRow) {
        dismiss()
        switch row.selection {
        case let .playlist(id): navigationCoordinator.navigateToPlaylistSection(playlistId: id)
        case let .album(id): navigationCoordinator.navigateToAlbumSection(albumId: id)
        case let .artist(id): navigationCoordinator.navigateToArtistSection(artistId: id)
        }
    }
}
