//
//  AddToPlaylistPicker.swift
//  Swiftify
//
//  The list of playlists a track can be filed into, with a field to find one.
//

import SwiftUI

/// A sheet that puts a track into a playlist: the account's own playlists as rows with a search
/// field over them.
///
/// **A sheet, not a submenu.** A `Menu` can hold neither a text field nor a scrollable list of a
/// hundred entries, and this account has more playlists than a menu can show — the submenu it
/// replaced listed the ones it could and offered no way to reach the rest.
struct AddToPlaylistSheet: View {
    let track: Track

    @Environment(AppStore.self) private var store
    @Environment(PlaylistService.self) private var playlistService
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var search = ""
    /// The playlist just added to, so the row says so before the sheet closes.
    @State private var addedTo: String?
    /// The field takes the focus itself: the sheet opens on a search, and without it the first
    /// thing typed went to the window behind.
    @FocusState private var searchFocused: Bool

    private var playlists: [Playlist] {
        let owned = store.userPlaylists.filter { $0.ownerId == store.userId }
        guard !search.isEmpty else { return owned }
        return owned.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("track.menu.add_to_playlist")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.top, 16)

            TextField("playlist.picker.prompt", text: $search)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .padding(.horizontal, 16)

            List(playlists) { playlist in
                Button {
                    add(playlist)
                } label: {
                    HStack(spacing: 10) {
                        Artwork(
                            images: playlist.images,
                            size: 28,
                            shape: AnyShape(.rect(cornerRadius: 4)),
                            symbol: "music.note.list",
                            symbolFont: .system(size: 12),
                            placeholderWhileLoading: true,
                        )

                        Text(playlist.name)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        if addedTo == playlist.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            // `.inset` draws a border of its own around the list, which on the glass panel read
            // as a second frame inside the sheet's edge.
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if playlists.isEmpty {
                    ContentUnavailableView(
                        "playlist.picker.empty",
                        systemImage: "music.note.list",
                    )
                }
            }

            HStack {
                Spacer()
                Button("action.done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(width: 380, height: 440)
        .padding(.bottom, 4)
        // One glass panel for the sheet, with the window's own background behind it rather than
        // the opaque sheet fill SwiftUI draws by default.
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .presentationBackground(.clear)
        .onAppear { searchFocused = true }
        .task {
            // Every page of the library, not the first one. The flat query is paged like the
            // rest, so a picker built from what happened to be loaded offered some of the
            // account's playlists and called it the list — the ones past the first page were
            // simply absent, which read as a search that found nothing.
            if store.userPlaylists.isEmpty, !store.playlistsPagination.isLoading {
                try? await playlistService.loadUserPlaylists()
            }
            while store.playlistsPagination.hasMore, !Task.isCancelled {
                try? await playlistService.loadMorePlaylists()
            }
        }
    }

    private func add(_ playlist: Playlist) {
        Task {
            do {
                try await playlistService.addTracksToPlaylist(playlistId: playlist.id, trackIds: [track.id])
                addedTo = playlist.id
                // Long enough to see the tick, then out of the way.
                try? await Task.sleep(for: .milliseconds(600))
                dismiss()
            } catch {
                playbackViewModel.errorMessage = String(localized: "error.add_to_playlist \(error.localizedDescription)")
            }
        }
    }
}

extension View {
    /// Presents the picker for `track` while `isPresented` is true.
    func addToPlaylistPicker(isPresented: Binding<Bool>, track: Track?) -> some View {
        modifier(AddToPlaylistPicker(isPresented: isPresented, track: track))
    }
}

private struct AddToPlaylistPicker: ViewModifier {
    @Binding var isPresented: Bool
    let track: Track?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            if let track {
                AddToPlaylistSheet(track: track)
            }
        }
    }
}
