//
//  PlaylistService.swift
//  Swiftify
//
//  Service for playlist-related operations.
//  Handles API calls and updates AppStore on success.
//

import Foundation

@MainActor
@Observable
final class PlaylistService {
    private let store: AppStore

    /// One run per playlist ID — see `InFlightRequests`.
    private let playlistRequests = InFlightRequests<Void>()

    /// The user's playlist list, whose pages are one run at a time under one key.
    private let listRequests = InFlightRequests<Void>()
    private static let listKey = "user-playlists"
    private let notFound = NotFoundMemory(.playlist)

    /// The account's own profile. The rootlist is addressed by the account's username, so library
    /// membership cannot change before it has loaded; `UserProfile.id` *is* the username, taken
    /// straight from `profileAttributes`.
    private let profileService: ProfileService

    /// The playlist reads and the item mutations. No token is passed in: both clients run on
    /// the keymaster grant and hold it themselves.
    private let partnerAPI: PartnerAPI

    /// The playlist's own existence — creating it, renaming it, and the library's list of
    /// them — which pathfinder has no operations for. See `PlaylistChanges.swift`.
    private let spclientAPI: SpclientAPI

    /// Contents from an earlier launch, so a page opens before the network answers.
    private let cache: PlaylistCache

    init(
        store: AppStore,
        partnerAPI: PartnerAPI = PartnerAPI(),
        spclientAPI: SpclientAPI = SpclientAPI(),
        profileService: ProfileService? = nil,
        cache: PlaylistCache = .shared,
    ) {
        self.store = store
        self.partnerAPI = partnerAPI
        self.spclientAPI = spclientAPI
        self.profileService = profileService ?? ProfileService(store: store, partnerAPI: partnerAPI)
        self.cache = cache
    }

    // MARK: - User Playlists

    /// Load the next page of the user's playlists, or the first if none is loaded.
    func loadUserPlaylists(forceRefresh: Bool = false) async throws {
        // Skip if already loaded and not forcing refresh (but only if we actually have data)
        if store.playlistsPagination.isLoaded, !forceRefresh, !store.playlistsPagination.hasMore, !store.userPlaylistIds.isEmpty {
            return
        }

        if forceRefresh {
            listRequests.cancel(Self.listKey)
            store.playlistsPagination.reset()
        }

        try await listRequests.run(Self.listKey) {
            try await self.store.loadLibraryPage(\.playlistsPagination) { offset in
                let page = try await self.partnerAPI.libraryPlaylists(offset: offset)
                // See AlbumService.loadUserAlbums: a superseded run must not write.
                try Task.checkCancellation()

                // Can be fewer than the page holds. Folders are excluded by asking for the
                // list flattened (see `PathfinderLibraryVariables`) rather than by being
                // filtered here, which also brings back the playlists nested inside them.
                let playlists = page.entities.compactMap { Playlist(pathfinder: $0) }
                self.store.upsertPlaylists(playlists)

                let playlistIds = playlists.map(\.id)
                if offset == 0 {
                    self.store.setUserPlaylistIds(playlistIds)
                } else {
                    self.store.appendUserPlaylistIds(playlistIds)
                }

                return (page.items?.count ?? 0, page.totalCount ?? 0)
            }
        }
    }

    /// Load more playlists (pagination)
    func loadMorePlaylists() async throws {
        guard store.playlistsPagination.hasMore, !listRequests.isRunning(Self.listKey) else {
            return
        }
        try await loadUserPlaylists()
    }

    // MARK: - Playlist Hierarchy

    /// One run for the root of the playlist tree, and one per folder whose contents are open.
    private let hierarchyRequests = InFlightRequests<Void>()

    /// Spotify's own order of the library, read with the tree.
    ///
    /// **`libraryV3` does not answer in it.** Its rows come back in the account's *recency*
    /// order, with any pinned entry first, so a custom order written to the rootlist would never
    /// show — which is exactly what a drag looked like before this: written, then put back. The
    /// rootlist is the order every client draws, so the rows are sorted by it here.
    private var rootlistOrder: [String] = []
    private let folderRequests = InFlightRequests<Void>()
    private static let hierarchyKey = "playlist-hierarchy"

    /// Loads the root of the playlist tree, or its next page.
    ///
    /// The flat list above and this tree are two requests on purpose: Spotify's `flatten` flag
    /// either preserves folders (and hides what they hold until each is opened) or returns every
    /// playlist with no folders. The app needs both — the tree for the sidebar, the flat list for
    /// everything keyed on `userPlaylistIds` and for the fallback when the tree cannot be read.
    func loadPlaylistHierarchy(forceRefresh: Bool = false) async throws {
        if store.playlistHierarchyPagination.isLoaded,
           !forceRefresh,
           !store.playlistHierarchyPagination.hasMore
        {
            return
        }

        if forceRefresh {
            hierarchyRequests.cancel(Self.hierarchyKey)
            store.preparePlaylistHierarchyRefresh()
        }

        try await hierarchyRequests.run(Self.hierarchyKey) {
            try await self.store.loadLibraryPage(\.playlistHierarchyPagination) { offset in
                if offset == 0 { await self.refreshRootlistOrder() }

                let page = try await self.partnerAPI.libraryPlaylistHierarchy(folderUri: nil, offset: offset)
                // A superseded run must not write; see `loadUserPlaylists`.
                try Task.checkCancellation()

                self.applyHierarchyPage(page, in: nil, reset: offset == 0)
                return (page.items?.count ?? 0, page.totalCount ?? 0)
            }
        }
    }

    /// Loads one folder's direct children, or their next page.
    func loadFolderContents(folderUri: String, forceRefresh: Bool = false) async throws {
        let pagination = store.folderPagination(folderUri)
        if pagination.isLoaded, !forceRefresh, !pagination.hasMore {
            return
        }

        if forceRefresh {
            folderRequests.cancel(folderUri)
            store.prepareFolderContentsRefresh(folderUri)
        }

        try await folderRequests.run(folderUri) {
            try await self.store.loadFolderPage(folderUri) { offset in
                if offset == 0 { await self.refreshRootlistOrder() }

                let page = try await self.partnerAPI.libraryPlaylistHierarchy(
                    folderUri: folderUri,
                    offset: offset,
                )
                try Task.checkCancellation()

                self.applyHierarchyPage(page, in: folderUri, reset: offset == 0)
                return (page.items?.count ?? 0, page.totalCount ?? 0)
            }
        }
    }

    private func refreshRootlistOrder() async {
        guard let owner = try? await profileService.require(),
              let rootlist = try? await spclientAPI.rootlist(username: owner.id)
        else { return }
        rootlistOrder = rootlist.uris
    }

    /// The rootlist's entries at the library's own level: what is not between a folder's start
    /// and end markers. A folder's own marker stands for the folder, wherever it appears.
    private var rootEntries: [String] {
        var depth = 0
        var entries: [String] = []

        for uri in rootlistOrder {
            if uri.hasPrefix("spotify:start-group:") {
                if depth == 0 { entries.append(uri) }
                depth += 1
            } else if uri.hasPrefix("spotify:end-group:") {
                depth = max(depth - 1, 0)
            } else if depth == 0 {
                entries.append(uri)
            }
        }
        return entries
    }

    /// One folder's entries, in the order the rootlist holds them.
    private func folderEntries(_ folderUri: String) -> [String] {
        guard let hash = folderUri.split(separator: ":").last else { return [] }

        var inside = false
        var entries: [String] = []
        for uri in rootlistOrder {
            if uri.hasPrefix("spotify:start-group:\(hash)") { inside = true; continue }
            if uri.hasPrefix("spotify:end-group:\(hash)") { break }
            if inside { entries.append(uri) }
        }
        return entries
    }

    private func rank(_ row: PlaylistLibraryRow, in entries: [String]) -> Int? {
        switch row {
        case let .playlist(playlistId):
            return entries.firstIndex(of: "spotify:playlist:\(playlistId)")
        case let .folder(folderUri):
            guard let hash = folderUri.split(separator: ":").last else { return nil }
            return entries.firstIndex { $0.hasPrefix("spotify:start-group:\(hash)") }
        }
    }

    /// `rows` in Spotify's order. A row the rootlist does not name keeps the order the page gave
    /// it, after the ones it does — which is what an entry the account added on another client
    /// looks like until the next read.
    private func ordered(_ rows: [PlaylistLibraryRow], in folderUri: String?) -> [PlaylistLibraryRow] {
        let entries = folderUri.map(folderEntries) ?? rootEntries
        guard !entries.isEmpty else { return rows }

        return rows.enumerated()
            .sorted { lhs, rhs in
                let left = rank(lhs.element, in: entries) ?? entries.count + lhs.offset
                let right = rank(rhs.element, in: entries) ?? entries.count + rhs.offset
                return left < right
            }
            .map(\.element)
    }

    /// Stores the page's entities and its ordered rows. Folders become `PlaylistFolder`s, which
    /// have no page of their own: opening one lists its children.
    private func applyHierarchyPage(
        _ page: PathfinderLibraryPage<PathfinderPlaylist>,
        in folderUri: String?,
        reset: Bool,
    ) {
        var rows: [PlaylistLibraryRow] = []

        for entry in page.playlistEntries {
            switch entry {
            case let .playlist(pathfinderPlaylist):
                guard let playlist = Playlist(pathfinder: pathfinderPlaylist) else { continue }
                store.upsertPlaylist(playlist)
                rows.append(.playlist(playlist.id))

            case let .folder(uri, name, childCount):
                store.upsertFolder(PlaylistFolder(uri: uri, name: name, childCount: childCount))
                rows.append(.folder(uri))
            }
        }

        store.applyPlaylistLibraryRows(ordered(rows, in: folderUri), in: folderUri, reset: reset)

        // What `libraryV3` answered, in its order: the sidebar's rows come from here, and a
        // reorder only shows if this order is the rootlist's.
        let level = folderUri ?? "root"
        debugLog("PlaylistService", "hierarchy \(level): \(rows.prefix(20).map(\.id).joined(separator: " | "))")
    }

    // MARK: - Playlist Details

    /// Makes sure the playlist's metadata *and* its track list are in the store.
    ///
    /// Only what is missing goes over the network: a playlist that came from the
    /// library list or a search result already has its metadata, so just its tracks
    /// are fetched; on a second visit nothing is. A playlist opened on this Mac before
    /// is served from `PlaylistCache` first and checked against Spotify behind the
    /// page, so a restart does not put a spinner over rows already here. Concurrent
    /// callers share one run, and the run outlives a caller whose view was torn down
    /// mid-flight — see `InFlightRequests`.
    func ensurePlaylistLoaded(playlistId: String) async throws {
        guard store.playlists[playlistId]?.tracksLoaded != true else { return }

        // A playlist from this Mac's last session draws at once; the network is asked behind it
        // rather than in front of it, so a slow or absent connection does not hold the page back.
        if let cached = cache.entry(for: playlistId) {
            apply(cached, for: playlistId)
            refreshCachedPlaylist(playlistId: playlistId)
            return
        }

        try await notFound.load(playlistId) {
            try await playlistRequests.run(playlistId) {
                try await self.loadPlaylist(playlistId: playlistId)
            }
        }
    }

    /// Puts a cached playlist in the store through the same entry a fetch uses, so its items,
    /// total duration and `tracksLoaded` arrive together and cannot be left half-written.
    private func apply(_ entry: PlaylistCache.Entry, for playlistId: String) {
        store.upsertPlaylist(entry.playlist)
        store.upsertTracks(entry.tracks)
        store.setPlaylistTracks(
            entry.playlist.items,
            totalDurationMs: entry.playlist.totalDurationMs,
            for: playlistId,
        )
    }

    /// Checks a cached playlist against Spotify after its page has drawn.
    ///
    /// Unstructured on purpose: the caller has its rows and has returned, and the cancellation a
    /// torn-down `.task` would hand down must not abandon a refresh whose result the store wants.
    /// It shares the playlist's key, so a reorder's forced reload supersedes it instead of
    /// running beside it.
    private func refreshCachedPlaylist(playlistId: String) {
        Task {
            do {
                try await playlistRequests.run(playlistId) {
                    try await self.refreshCachedContents(playlistId: playlistId)
                }
            } catch {
                if !isCancellation(error) {
                    debugLog("PlaylistService", "Cached playlist \(playlistId) not refreshed: \(error)")
                }
            }
        }
    }

    private func refreshCachedContents(playlistId: String) async throws {
        let union = try await partnerAPI.playlist(id: playlistId)
        // A forced reload can supersede this run; it must not write over the fresher copy.
        try Task.checkCancellation()

        guard let (fetched, tracks) = union.entities() else {
            throw PartnerAPIError.emptyPayload
        }

        cache.store(fetched, tracks: tracks)

        let current = store.playlists[playlistId]
        // Compared over the item uids, not track ids: a playlist may hold the same recording
        // twice, and a reorder keeps every id while changing every row's place.
        let changed = current?.items.map(\.uid) != fetched.items.map(\.uid)
            || current?.name != fetched.name
            || current?.description != fetched.description
            || current?.images != fetched.images
            || tracks.contains(where: { store.tracks[$0.id] != $0 })
        guard changed else { return }

        store.upsertPlaylist(fetched)
        store.upsertTracks(tracks)
        store.setPlaylistTracks(
            fetched.items,
            totalDurationMs: fetched.totalDurationMs,
            for: playlistId,
        )
    }

    /// Re-fetches a playlist's track list, ignoring the cached copy.
    ///
    /// Reordering needs exactly this: it updates the store optimistically, so the
    /// cache holds the very order a rollback has to undo. Only the tracks are
    /// re-fetched — a reorder cannot change a playlist's metadata, so making the
    /// rollback depend on a second request that can fail on its own would only give
    /// it another way to leave the wrong order in place.
    ///
    /// It shares `ensurePlaylistLoaded`'s key, and therefore has to keep its
    /// postcondition — a caller can join either one. So a playlist that is somehow
    /// not in the store still gets loaded whole here; this only *adds* the guarantee
    /// that the tracks are freshly fetched.
    ///
    /// A forced reload means the store's copy is already known to be wrong — after an add,
    /// whose rows carry locally generated uids, or after a move, whose order is optimistic. So
    /// if the refetch does not land, the contents are marked stale: left marked loaded, nothing
    /// would fetch them again for the rest of the session, and a `local:` uid is one the
    /// service has never heard of, so the row it names can be neither removed nor moved.
    ///
    /// Not when this run was *superseded*, though. The run that replaced it owns the outcome
    /// and marks the contents stale itself if it fails in turn — which is why this lives here
    /// rather than in each caller's `catch`, where whichever run happened to be cancelled last
    /// would decide.
    func reloadPlaylistTracks(playlistId: String) async throws {
        playlistRequests.cancel(playlistId)

        do {
            try await playlistRequests.run(playlistId) {
                try await self.loadPlaylist(playlistId: playlistId, forceTracks: true)
            }
        } catch {
            // Cancellation reaches here in two forms, because the run can be cut at two
            // points: `loadPlaylist` checks cancellation itself, and `URLSession` reports a
            // cancelled task as a `URLError` rather than a `CancellationError`.
            if !isCancellation(error) {
                store.invalidatePlaylistTracks(for: playlistId)
            }
            throw error
        }
    }

    /// Loads a playlist and its contents in **one** request.
    ///
    /// `fetchPlaylist` answers with both, so the two-branch shape this replaces — details
    /// cached, tracks not — has nothing left to skip.
    private func loadPlaylist(playlistId: String, forceTracks: Bool = false) async throws {
        if !forceTracks, let known = store.playlists[playlistId], known.tracksLoaded {
            return
        }

        let union = try await partnerAPI.playlist(id: playlistId)
        // A reload can supersede this run; it must not write over the fresher order.
        try Task.checkCancellation()

        guard let (playlist, tracks) = union.entities() else {
            throw PartnerAPIError.emptyPayload
        }

        store.upsertPlaylist(playlist)
        store.upsertTracks(tracks)
        store.setPlaylistTracks(
            playlist.items,
            totalDurationMs: playlist.totalDurationMs,
            for: playlistId,
        )
        cache.store(playlist, tracks: tracks)
    }

    // MARK: - Playlist Mutations

    /// Creates a playlist and lists it in the user's library.
    ///
    /// **Two writes where `POST /me/playlists` was one.** The playlist service makes the
    /// playlist and answers its uri; nothing puts it in the library until the rootlist is told
    /// to hold it. Measured 2026-08-14 — the web client sends both.
    func createPlaylist(name: String, description: String? = nil) async throws -> Playlist {
        let owner = try await profileService.require()

        let id = try await spclientAPI.createPlaylist(name: name, description: description)
        try await spclientAPI.addPlaylistToLibrary(username: owner.id, playlistId: id)

        // Built here rather than fetched back: everything a new playlist has is already known,
        // and it is empty by construction — so `tracksLoaded` is true in the strong sense, not
        // as an assumption. See the "cache what was fetched" rule.
        let playlist = Playlist(
            id: id,
            name: name,
            description: description,
            images: ImageSet(variants: []),
            uri: "spotify:playlist:\(id)",
            isPublic: false,
            ownerId: owner.id,
            ownerName: owner.displayName,
            items: [],
            totalDurationMs: 0,
            knownTrackCount: 0,
            tracksLoaded: true,
        )

        store.addPlaylistToUserLibrary(playlist)
        return playlist
    }

    /// Renames a playlist, changes its description, or both.
    func updatePlaylistDetails(
        playlistId: String,
        name: String? = nil,
        description: String? = nil,
    ) async throws {
        // A cached page's background check must not land the old name over this change.
        playlistRequests.cancel(playlistId)

        try await spclientAPI.changePlaylistAttributes(
            id: playlistId,
            name: name,
            description: description,
        )

        store.updatePlaylistDetails(
            id: playlistId,
            name: name,
            description: description,
        )
    }

    /// Sets a playlist's cover from an image file the user picked (`PlaylistCoverImage`).
    func changePlaylistCover(playlistId: String, imageAt url: URL) async throws {
        playlistRequests.cancel(playlistId)

        guard let jpeg = await PlaylistCoverImage.jpeg(contentsOf: url) else {
            throw PlaylistCoverError.notAnImage
        }
        try await spclientAPI.changePlaylistCover(id: playlistId, jpeg: jpeg)
        await refreshCover(of: playlistId)
    }

    /// Takes a playlist's cover away, so Spotify shows its own again.
    func removePlaylistCover(playlistId: String) async throws {
        playlistRequests.cancel(playlistId)

        try await spclientAPI.removePlaylistCover(id: playlistId)
        await refreshCover(of: playlistId)
    }

    /// Reads a playlist's cover again after a change, which answers nothing about the sizes
    /// Spotify makes of it: the store's `ImageSet` would go on showing the old one. One page of
    /// one item, since nothing else moved. The change went through either way, so a failed read
    /// leaves the old cover until the playlist is next loaded.
    private func refreshCover(of playlistId: String) async {
        do {
            guard let (playlist, _) = try await partnerAPI.playlistDetails(id: playlistId).entities() else { return }
            store.updatePlaylistDetails(id: playlistId, images: playlist.images)
        } catch {
            debugLog("PlaylistService", "Cover of \(playlistId) not read again: \(error)")
        }
    }

    /// Deletes a playlist — which is to say, drops it from the user's library.
    ///
    /// The same call as `unfollowPlaylist` below, and the Web API said so too: `DELETE
    /// /playlists/{id}/followers` served both. The two names are kept because the two menu
    /// items mean different things to the person clicking them.
    func deletePlaylist(playlistId: String) async throws {
        try await removeFromLibrary(playlistId: playlistId)
    }

    /// Stops following someone else's playlist.
    func unfollowPlaylist(playlistId: String) async throws {
        try await removeFromLibrary(playlistId: playlistId)
    }

    private func removeFromLibrary(playlistId: String) async throws {
        let owner = try await profileService.require()
        try await spclientAPI.removePlaylistFromLibrary(
            username: owner.id,
            playlistId: playlistId,
        )

        store.removePlaylistFromUserLibrary(playlistId)
    }

    /// Follows (saves) a playlist into the user's library.
    func followPlaylist(playlistId: String) async throws {
        let owner = try await profileService.require()
        try await spclientAPI.addPlaylistToLibrary(username: owner.id, playlistId: playlistId)

        store.addPlaylistToUserLibraryById(playlistId)
    }

    // MARK: - Order and folders

    /// Puts a playlist where another row of the sidebar stands — one level of the tree — at
    /// Spotify as well as here.
    ///
    /// **The rootlist is the library**, and a move is a `MOV` of its entries: the indices are
    /// read from the rootlist immediately before the write, because they are positions in *that*
    /// list — folder markers included — and nothing else in the app can number them. An anchor
    /// row inside a folder is how a playlist goes into one, and a row at the root is how it comes
    /// back out.
    ///
    /// The local order written before this call is the optimistic one, and it is dropped once
    /// Spotify has the move: from then on the list it answers is the truth.
    func movePlaylist(_ playlistId: String, before row: PlaylistLibraryRow) async throws {
        try await movePlaylist(playlistId, anchoredTo: row, landing: .before)
    }

    /// Puts a playlist behind another row of its level. A drop past the last row has no row to
    /// go in front of, so the one it lands behind is the anchor.
    func movePlaylist(_ playlistId: String, after row: PlaylistLibraryRow) async throws {
        try await movePlaylist(playlistId, anchoredTo: row, landing: .after)
    }

    /// Moves a playlist to the top of a folder, at Spotify. A folder is a group in the rootlist,
    /// so the anchor is its start marker, which is read rather than composed — the entry carries
    /// the folder's name after its hash.
    func movePlaylist(_ playlistId: String, into folder: PlaylistFolder) async throws {
        try await movePlaylist(playlistId, anchoredTo: .folder(folder.uri), landing: .after)
        await applyOrder(folder: folder.uri)
    }

    /// Takes a playlist out of a folder and back to the library's own level, at Spotify: it is
    /// put in front of the library's first row, or at the front where there is none.
    func movePlaylistToLibrary(_ playlistId: String) async throws {
        if let first = store.playlistHierarchyRows.first(where: { $0 != .playlist(playlistId) }) {
            try await movePlaylist(playlistId, anchoredTo: first, landing: .before)
        } else {
            let owner = try await profileService.require()
            let rootlist = try await spclientAPI.rootlist(username: owner.id)
            guard let from = rootlist.uris.firstIndex(of: Self.playlistURI(playlistId)) else {
                throw PlaylistOrderError.playlistNotInLibrary
            }
            try await spclientAPI.moveInRootlist(
                username: owner.id,
                from: from,
                to: 0,
                baseRevision: rootlist.revision,
            )
            await applyOrder()
        }
    }

    private enum Landing {
        case before, after
    }

    /// The one move every caller goes through: read the order, work out the two indices, write.
    private func movePlaylist(
        _ playlistId: String,
        anchoredTo row: PlaylistLibraryRow,
        landing: Landing,
    ) async throws {
        let owner = try await profileService.require()
        let rootlist = try await spclientAPI.rootlist(username: owner.id)
        let itemUri = Self.playlistURI(playlistId)

        guard let from = rootlist.uris.firstIndex(of: itemUri) else {
            throw PlaylistOrderError.playlistNotInLibrary
        }

        let anchor = try anchorURI(for: row, in: rootlist)

        // The index is the one the entry takes in the list it has been taken out of first, which
        // is what `MOV`'s `toIndex` means to the service.
        var remaining = rootlist.uris
        remaining.remove(at: from)
        guard let anchorIndex = remaining.firstIndex(of: anchor) else {
            throw PlaylistOrderError.anchorNotInLibrary
        }

        try await spclientAPI.moveInRootlist(
            username: owner.id,
            from: from,
            to: landing == .before ? anchorIndex : anchorIndex + 1,
            baseRevision: rootlist.revision,
        )
        await applyOrder()
    }

    /// The rootlist uri a row stands for: a playlist's own, or a folder's start marker.
    private func anchorURI(for row: PlaylistLibraryRow, in rootlist: Rootlist) throws -> String {
        switch row {
        case let .playlist(playlistId):
            return Self.playlistURI(playlistId)
        case let .folder(folderUri):
            guard let anchor = rootlist.folderAnchor(forFolderUri: folderUri) else {
                throw PlaylistOrderError.folderNotInLibrary
            }
            return anchor
        }
    }

    /// After Spotify took a move: the list is read again, with the folders that were open, and
    /// only then is the drag's overlay dropped — so the row never jumps back to where it was
    /// while the read is out.
    private func applyOrder(folder: String? = nil) async {
        let openFolders = Array(store.playlistFolderRows.keys)

        try? await loadPlaylistHierarchy(forceRefresh: true)
        for folderUri in openFolders + [folder].compactMap(\.self) {
            try? await loadFolderContents(folderUri: folderUri, forceRefresh: true)
        }

        PlaylistOrderStore.shared.clearOrders()
    }

    private static func playlistURI(_ playlistId: String) -> String {
        "spotify:playlist:\(playlistId)"
    }

    // MARK: - Track Operations

    /// Add tracks to a playlist
    func addTracksToPlaylist(
        playlistId: String,
        trackIds: [String],
    ) async throws {
        playlistRequests.cancel(playlistId)

        try await partnerAPI.addToPlaylist(
            playlistId: playlistId,
            trackUris: trackIds.map { "spotify:track:\($0)" },
        )

        // Optimistically, then reload. The mutation does not return the uids Spotify assigned,
        // and a row without its real uid cannot be removed or reordered — so the placeholder
        // rows exist only long enough for the refresh to replace them.
        for trackId in trackIds {
            store.addTrackToPlaylist(trackId, playlistId: playlistId)
        }

        // A failed reload marks the contents stale on its own — see `reloadPlaylistTracks`.
        try await reloadPlaylistTracks(playlistId: playlistId)
    }

    /// Remove **occurrences** from a playlist, named by uid.
    ///
    /// Not by track id, and there is deliberately no by-track-id variant to fall back to: a
    /// playlist can hold the same song more than once, the Web API path this replaces removed
    /// every copy of it, and the interim version here removed whichever copy came first. A uid
    /// names the row the user actually chose, and every caller now has one.
    func removePlaylistItems(
        playlistId: String,
        uids: [String],
    ) async throws {
        // The removal is the fresher truth: a background check that answered before it must not
        // put the rows back.
        playlistRequests.cancel(playlistId)

        try await partnerAPI.removeFromPlaylist(playlistId: playlistId, uids: uids)

        for uid in uids {
            store.removePlaylistItem(uid: uid, playlistId: playlistId)
        }
    }

    /// The order shown while a row is dragged, written into the store so the list redraws. The
    /// drop reads the order back to name the move (`movePlaylistItem`), whose reload then puts
    /// in the order the server applied.
    func previewMove(playlistId: String, fromIndex: Int, toIndex: Int) {
        store.movePlaylistTrack(playlistId: playlistId, fromIndex: fromIndex, toIndex: toIndex)
    }

    /// Move one item to sit before another, both named by uid.
    func movePlaylistItem(
        playlistId: String,
        uid: String,
        beforeUid: String?,
    ) async throws {
        playlistRequests.cancel(playlistId)

        // No `beforeUid` means the end of the list, which the enum spells as its own move type
        // rather than as a position.
        let position = beforeUid.map(PlaylistItemPosition.before(uid:)) ?? .bottom

        try await partnerAPI.moveInPlaylist(
            playlistId: playlistId,
            uids: [uid],
            position: position,
        )

        // Re-fetch to pick up the order the server actually applied
        try await reloadPlaylistTracks(playlistId: playlistId)
    }
}

nonisolated enum PlaylistCoverError: Error, LocalizedError {
    case notAnImage

    var errorDescription: String? {
        "The file is not an image Swiftify can read"
    }
}

/// A move that Spotify cannot be told about: the folder the row names is not in its rootlist,
/// which happens when the two libraries disagree — a folder the flat query returned but the
/// account no longer has, or one the tree read before a change on another client.
nonisolated enum PlaylistOrderError: Error, LocalizedError {
    case folderNotInLibrary
    case playlistNotInLibrary
    case anchorNotInLibrary

    var errorDescription: String? {
        switch self {
        case .folderNotInLibrary:
            "Spotify's library does not have that folder. Refresh, and try again."
        case .playlistNotInLibrary:
            "Spotify's library does not have that playlist. Refresh, and try again."
        case .anchorNotInLibrary:
            "The row this was dropped on is not in Spotify's library any more. Refresh, and try again."
        }
    }
}
