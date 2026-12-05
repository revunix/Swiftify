# Playlists stay cached on disk, and a page opens without a request

Status: **Done**, 2026-12-05. Built as `PlaylistCache`, with the entities gaining `Decodable`.
Components: `Swiftify/Store/PlaylistCache.swift`, `Swiftify/Store/Services/PlaylistService.swift`,
`Swiftify/Views/PreferencesView.swift`, `Swiftify/Store/AppStore.swift`
Found: 2026-12-05, from "playlists reload on every first click" — the cache is memory-only, so a
restart throws it away

## Summary

A playlist's tracks are kept in memory and nowhere else, so after a launch every playlist is
fetched again the first time it is opened. A copy on disk, read at launch, makes the page open at
once; the network is then only asked whether the copy is still current.

## Problem

`PlaylistService.ensurePlaylistLoaded` returns early when `store.playlists[id]?.tracksLoaded` is
true — which is correct within a session and useless across one. `Playlist` and its items live in
`AppStore` only; nothing writes them to disk, unlike `playHistory.json`, which already shows the
pattern the app uses for a durable document.

Spotifast, whose approach prompted this, keeps playlists and lyrics on disk and refreshes from
Spotify Connect pushes plus a periodic fallback rather than reloading a page when it opens.

## Solution

- **`PlaylistCache`** — a `@MainActor @Observable` singleton beside `RecentSearchStore`: one JSON
  document in Application Support (`playlist-cache.json`), holding per playlist id the encoded
  `Playlist`, its `PlaylistItem`s, the tracks those items name, and when it was written. Encoded
  as one blob and rewritten on a debounce, so a page that is opened and closed costs one write.
- **Read at launch, and on a miss**: `ensurePlaylistLoaded` checks the store, then the cache; a
  hit upserts the playlist and its tracks and sets `tracksLoaded`, so the page draws without a
  request. `AppStore.setPlaylistTracks` already takes exactly what the cache stores.
- **Refresh in the background, not in place**: after a cache hit, the same run fetches the
  playlist's details, compares the item uids with the cached ones, and only writes the store when
  they differ. Nothing flickers: the page is already showing, and the reload replaces the list
  when it lands.
- **Bound the size**: a cap of e.g. 200 playlists, least-recently-opened first out, so the
  document cannot grow without limit; the timestamp in the entry is what the eviction orders by.
- **Settings**: a row under General with the document's size and "Cache leeren", calling
  `PlaylistCache.clear()` — Spotifast shows the same, and a cache with no way to empty it is a
  leak a user cannot see.

### Zwei Fallstricke, die beim Umsetzen zuerst zu beachten sind

- **Verglichen wird über die `PlaylistItem`-Uids, nicht über Track-Ids.** Eine Playlist kann
  dieselbe Aufnahme zweimal enthalten und dieselbe Aufnahme unter zwei Markt-Ids auftauchen
  (`AGENTS.md`, „Track identity is the market id"). Die Uid ist die Kennung der Zeile; ein
  Vergleich über Track-Ids hielte eine umsortierte Playlist für unverändert oder eine
  unveränderte für neu.
- **Ein Cache-Treffer schreibt allein über `AppStore.setPlaylistTracks`.** Das ist der eine
  Eingang, der `items`, `totalDurationMs` und `tracksLoaded` gemeinsam setzt; ein Treffer, der
  die Felder einzeln setzt, lässt `tracksLoaded` oder die Gesamtdauer zurück und die Seite zeigt
  dann eine halbe Playlist — oder lädt doch wieder.

- **The entities do not round-trip.** `Playlist`, `PlaylistItem` and `Track` are `Encodable` and
  not `Decodable` — they are written for debug output, never read back — so the cache cannot be
  `JSONDecoder` of them, which a first attempt proved by failing to compile. Either those types
  gain `Decodable` (and their hand-written initialisers keep their invariants), or the cache has
  its own `CachedPlaylist` shape: `id`, `name`, `items` as `(uid, trackId)`, and the tracks as a
  small `CachedTrack`. The second is the smaller change and keeps the entity layer untouched.

## Verification

- A unit test with a temporary directory: a written playlist comes back with its items, and
  `clear()` leaves nothing.
- A test for the service path: a cached playlist opens with no partner request, and a changed
  uid list replaces it.
- By hand: open a playlist, quit, relaunch, open it again — it must draw before any request
  appears in the Debug log (`SpclientAPI`/`PartnerAPI`).
