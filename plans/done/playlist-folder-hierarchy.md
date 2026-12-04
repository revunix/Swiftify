# Playlist folders: show the hierarchy Spotify has

Status: **Done**, 2026-12-03. Unconfirmed against the live account: the request shape is the web
client's — `folderUri` per level with `flatten: false` — and the decode is pinned to the recorded
folder in `PathfinderLibraryTests`, but `folderUri` itself was not probed here.
Components: `Spotifly/PartnerAPI/PathfinderLibrary.swift`, `Spotifly/PartnerAPI/PathfinderSearch.swift`,
`Spotifly/PartnerAPI/PartnerAPI.swift`, `Spotifly/Store/Entities.swift`, `Spotifly/Store/AppStore.swift`,
`Spotifly/Store/Services/PlaylistService.swift`, `Spotifly/Views/SidebarView.swift`,
`Spotifly/Views/LoggedInView.swift`
Found: 2026-08-13, splitting the "does not attempt" note out of task 12 in
`plans/done/single-grant-partner-api.md`

## Summary

The Playlists section is a flat list. Spotify's `libraryV3` has the folder hierarchy, and
Spotifly drops it. Nothing is broken, because every playlist is shown, including those inside
folders. Showing the tree is a feature the client APIs made possible, not a debt.

## Problem

### The flat list is not a workaround

Worth stating first, because "folders are not built" invites someone to treat the current
behaviour as broken. It is not: **every playlist is shown, including the ones inside folders.**
That is exactly what `/me/playlists` returned for the Web API's whole life, so nothing regressed
when the library moved to `libraryV3`, and nothing needs fixing to keep parity.

What is new is that Spotify's own API *has* the hierarchy and this app throws it away. The Web
API never exposed folders at all; `libraryV3` does. So this is a feature the client APIs made
possible, not a debt the migration created.

### What the API offers, measured

Two variables decide it, measured 2026-08-13 against an account with four folders
(`PathfinderLibraryVariables`):

| `flatten` | `includeFoldersWhenFlattening` | result |
| --- | --- | --- |
| `false` | either | 14 items: 10 playlists and 4 folders, folder contents hidden |
| `true` | `true` | 38 items: 34 playlists and 4 folders |
| `true` | `false` | **34 items: every playlist, no folders** — what the app sends |

Two more variables exist and are currently sent as their empty defaults: `expandedFolders:
[String]` and `folderUri: String?`. Their names say what they are for, and **neither has been
exercised** — nobody here has sent a folder uri or a non-empty expanded list and looked at the
answer. That is the first thing to measure, and the cheapest: it decides whether the hierarchy
arrives in one request or one request per open folder.

### The trap already paid for

**A folder decodes cleanly as a playlist.** It carries a `uri` and a `name` and nothing in the
shape distinguishes it, so the only thing that tells them apart is the uri's kind:
a folder is `spotify:user:<user>:folder:<hash>`, where a playlist is `spotify:playlist:<id>`.

Taking the last component of a uri returns the hash and yields a folder that looks like a
playlist with a plausible id — it renders as a row and answers "Spotify returned no data" when
opened. `SpotifyURI.id(from:kind:)` exists because of this, and `PathfinderPlaylist.id` is
kind-checked where the other entities are not.

**That guard is what currently drops folders**, silently and by design. Anyone building this
feature has to stop relying on it as a filter and start treating a folder as its own kind —
which means the change is not additive: removing the drop without adding a `Folder` entity puts
the broken rows straight back.

## Solution

### What shipped

- **Two requests, not one.** `PathfinderLibraryVariables.flatten` forces a choice: `true` gives
  every playlist and no folders, `false` preserves folders but hides what they hold. The flat
  list stays on `flatten: true` because the start page, the overview grid and everything keyed on
  `userPlaylistIds` read it, and it is also the sidebar's fallback. The tree is a second request
  with `flatten: false` and `includeFoldersWhenFlattening: true`.
- **A folder's contents are one level per request.** `libraryV3` accepts `folderUri`, and macOS
  clients (ArchiveTune; the web-player query notes) send the folder's own uri with
  `flatten: false` to list its direct children. `PlaylistService.loadFolderContents(folderUri:)`
  does that, pages it like the flat list, and caches the rows per uri until a refresh.
- **`PlaylistFolder` is keyed by its full uri** (`Store/Entities.swift`). It is not a `Playlist`
  and has no page: a folder row opens in place, as Spotify's own clients do. `PlaylistLibraryRow`
  is the ordered entry — `.playlist(id)` or `.folder(uri)` — for the root and each open folder.
- **Decoding is kind-first.** `PathfinderLibraryItem.Wrapper` now reads `__typename` and `_uri`;
  `PathfinderLibraryPage.playlistEntries` turns a `LibraryFolderResponse` into a folder (its
  `folderCount` + `playlistCount` are the child count) and leaves `entities` alone for every
  caller that wants the flat list. A folder still decodes as `PathfinderPlaylist`, and its
  `PathfinderPlaylist.id` is still nil — that kind check remains the thing that keeps it out of
  the playlist tables.
- **The sidebar draws the tree** (`PlaylistTreeRows`): a folder is a button with a rotating
  chevron, its children indented, nested folders recursing; more rows arrive through a
  `LoadMoreRow` as the folder is scrolled. Newly created or followed playlists are inserted at the
  root, and a removed one is taken out of the root and every open folder
  (`AppStore.addPlaylistToUserLibrary` / `removePlaylistFromUserLibrary`).
- **The refresh action reloads both**: the flat list and the tree
  (`LoggedInView.refreshAction(for: .playlists)`).

### What not to do

Do not make folders a *filter* on the existing list. The pagination is offset-based over the
list Spotify returns, so a client-side regroup of one page reorders within that page only, and
the tree changes shape as later pages arrive.

## Verification

- `xcodebuild -project Spotifly.xcodeproj -scheme Spotifly -configuration Debug
  -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO` → **BUILD SUCCEEDED**.
- `PathfinderLibraryTests` — the recorded `libraryV3` page now decodes its folder as a
  `.folder(uri:name:childCount:)` at the right position, while the flat `entities` still drops
  it; the hierarchy variables encode `flatten: false`, `folderUri` and
  `includeFoldersWhenFlattening: true`.
- `NavigationCoordinatorTests`, `PlaylistServiceTests`, `AppStoreCacheTests` — all passed.
- Not verified: the live `folderUri` response (no signed-in session could be launched on this
  machine: the debug build hangs on a keychain prompt) and the sidebar's on-screen tree
  (`ImageRenderer` cannot draw a SwiftUI `List`).

