# The sidebar's playlist order is Spotify's rootlist, and a drag writes to it

Status: **Done**, 2026-12-04. Unconfirmed against the live account: the `MOV` shape is the proto's
and the one community clients send, and no reorder was watched arriving on another client from here
(the local build is unsigned, so it cannot reach a signed-in session). What is pinned is the encoded
body in `PlaylistChangeBodyTests`.
Components: `Swiftify/PartnerAPI/PlaylistChanges.swift`, `Swiftify/PartnerAPI/SpclientAPI.swift`,
`Swiftify/Store/Services/PlaylistService.swift`, `Swiftify/Views/SidebarView.swift`,
`Swiftify/Views/Components/PlaylistOrderStore.swift`
Found: 2026-12-04, the sidebar's playlists could be dragged but the order was local and never
reached Spotify

## Summary

Dragging a playlist in the sidebar now moves it in Spotify's library, so the order this Mac shows
is the order every client shows. The order used to be kept in `UserDefaults`, which meant another
client — and the next refresh here — put Spotify's own order back.

## Problem

`PlaylistOrderStore` held the order, the folder assignments and the pins in local defaults, with a
comment saying why: "Spotify's library query has no move of its own". That was true of the *query*
and wrong about the service: the library is the account's rootlist, a list like any other, and the
playlist service moves its entries with a `MOV` op. Because the order was local, a drag was a
preference on this Mac rather than a change to the library — and a folder move was worse, since the
playlist stayed in its folder at Spotify and returned there on any other client.

## Solution

- **One op, written against the rootlist.** `PlaylistOp.move` encodes
  `{"kind":"MOV","mov":{"fromIndex":…,"length":1,"toIndex":…}}`; `SpclientAPI.moveInRootlist`
  posts it to `playlist/v2/user/{username}/rootlist/changes`, the endpoint membership already uses.
- **By index, read immediately before the write.** `playlist4_external`'s `Mov` also takes
  `items` with `addBeforeItem`/`addAfterItem` anchors, and the community clients that drop a
  playlist into a folder use those — but an anchored move against the rootlist was answered `200`
  and changed nothing (2026-12-04), while the index form is the one captured from the client
  Spotify serves (`{"fromIndex":5,"length":1,"toIndex":0}`). The indices are positions in the
  rootlist, folder markers included, so they are numbered from a fresh `GET …/rootlist` and never
  from the sidebar's own row numbers.
- **A folder is a group in the rootlist**, `spotify:start-group:<hash>:<name>` … `spotify:end-group:<hash>`,
  while `libraryV3` calls the same folder `spotify:user:<user>:folder:<hash>`. The start marker is
  matched by the hash from that read, because the entry carries the folder's name and the other
  uri cannot spell it; a drop onto a folder lands at the index after it.
- **The sidebar is sorted by the rootlist, not by `libraryV3`.** The two disagree: read on
  2026-12-04, a 97-entry rootlist began `37i9…, 53Gfy…, 37i9…(DJ), 0rxu…`, while `libraryV3` for
  the same account answered `53Gfy…, 0rxu…, 37i9…`, with three folders near the top that the
  rootlist holds elsewhere — its own recency order, pinned first. A move written to the rootlist
  therefore looked like it bounced straight back. The tree's rows are now sorted against the
  rootlist read with the page (`rootEntries`, `folderEntries`), each folder's children by the
  entries between its markers, and a row the rootlist does not name keeps the page's own order at
  the end.
- **The local order is now the drag's overlay only.** It is written as the row is dropped so the
  list redraws under the pointer, and dropped once Spotify's own order has been read back
  (`PlaylistService.applyOrder`); a failed write drops it too, which puts the rows back. Folder
  assignments and their persistence went with it — the folder a playlist is in is Spotify's fact
  now, not this Mac's.
- **Folders are no longer draggable**, only drop targets: moving a group's marker is a different
  write from the playlist move here, and doing it locally would have been the same bug again.
- **The tree is flattened into real `List` rows.** It used to be a view that recursed into open
  folders, which made the whole tree the content of *one* row: a drag never started, because there
  was no row to grab, and no drop indicator could be drawn. `playlistItems` now walks the same
  hierarchy into a flat array — depth, parent and a folder's "load more" row included — so each
  playlist is a row the sidebar's `List` can drag.
- **The reorder is the list's own `onMove`, not a row's `onDrag`.** An `onDrag` per row in a
  sidebar `List` stuttered and drew no indicator; `onMove` takes the drag itself and draws the line
  the row lands on. It hands over a flat index, so the row at that index names the move: the
  dragged playlist goes in front of it, at whatever level it sits — a row inside a folder is how a
  playlist goes into one, a row at the root is how it comes back out, and a drop past the last row
  anchors after the one it lands behind.

## Verification
- `PlaylistChangeBodyTests` pins the encoded `MOV` bodies — before a row, after a folder's start
  marker — and that a folder uri resolves to the rootlist entry the rootlist actually holds.
- `PlaylistMoveTests` covers the service: a sibling move is one write with no rootlist read, a
  folder move reads the rootlist first, and a folder Spotify does not hold throws instead of
  writing against an anchor that is not there.
- `PlaylistOrderStoreTests` still cover the overlay and pins.
- **Owed:** a drag on a signed-in build, checking that the order arrives on the phone and that a
  playlist dropped onto a folder is there after the refresh.
