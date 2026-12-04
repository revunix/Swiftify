# Music.app: Aufbau und UI-Architektur

Stand: macOS 27.3 (Build 23A344017), Music.app aus `/System/Applications/Music.app`.
Untersuchung mit REA (Bundle-Ressourcen, IB-Dekodierung, Asset-Katalog) plus Mach-O-Symboltabellen. Kein Disassembler-Provider verfügbar (Ghidra/Hopper/IDA fehlen), daher keine Dekompilierung.

**Ergebnis: Music.app ist weiterhin eine AppKit-App mit iTunes-Erbe – aber mit SwiftUI-Inseln für die modernen Bereiche (Apple-Music-Katalog, Immersive Player, Lyrics).**

## Bundle

| Teil | Inhalt |
|---|---|
| `MacOS/Music` | 68,6 MB, universal (arm64e + arm64e.x1), 151 gelinkte Libraries |
| `Resources` | 34 Nibs, 1 Storyboard (`MAPreferences`), `Assets.car` (15 MB, 7148 Records) |
| `PlugIns` | `MusicCacheExtension` (Cache-Delete), `MusicStorageExtension` (Speicherverwaltung), `com.apple.Music.web.bundle` (WebKit/JavaScriptCore-Bundle, v1.7.3) |
| `XPCServices` | `VisualizerService.xpc` – eigener View-Service für den Visualizer |

## UI-Architektur

```mermaid
flowchart TB
  subgraph Shell["AppKit-Shell (programmatisch)"]
    MWC["MainWindowController<br/>+ MainWindowRootController"]
    MSVC["MainSplitViewController<br/>(Sidebar | Content | Inspector)"]
    TB["NSToolbar<br/>Filter-/Import-/Scope-Items"]
    SB["SidebarPlatOutlineView<br/>+ SidebarFooterController"]
    PC["MPContentView<br/>Lyrics-/Queue-Drawer"]
    PL["MPTransportPlatter / MPTitlePlatter<br/>MPScrubberPlatter (Swift, NSView)"]
    MENU["MainMenu.nib · 26 JRNSMenu<br/>264 Items"]
  end
  subgraph SwiftUI["SwiftUI-Inseln"]
    HOST["NSHostingView"]
    MUI["MusicUI.framework<br/>(Katalog, Playlist Playground)"]
    SM["_SwiftMedia_SwiftUI<br/>Immersive Player"]
  end
  MSVC --> PC
  PC --> HOST
  HOST --> MUI
  HOST --> SM
  MSVC --> SB
  MWC --> MSVC
  MWC --> PL
```

Belege: `MainSplitViewController` besitzt `doShowHideLyrics:`, `doShowHidePlayQueue:`, `selectedInspector`, `_splitView:canSpringLoadRevealArrangedSubview:`; `MPContentView` hat `isLyricsOpen`, `isQueueOpen`, `drawerHeight`, `currState`, `rollState`. Der Player ist Swift, aber klassisches AppKit (`initWithFrame:`, `flagsChanged:`, `doPlayPauseClicked:`).

## Hauptfenster (echter Screenshot, Fenster-ID 3804)

![Music.app Hauptfenster: Sidebar, Playlist-Header, Trackliste, Player-Leiste](screenshot-music-app-main-window.png)

Sichtbar: Sidebar mit Search/Home/Radio, Library-Pins, Store, Playlists; Content mit großem Playlist-Header und Shuffle/Play/Download; Trackliste mit Song/Artist/Time, Rating-Sternen, Download-Status und Kontextmenü; unten die Transport-Leiste mit Lyrics-, Queue- und Lautstärke-Icons; unten links das Account-Bild.

## Menüs und Einstellungen

- `MainMenu.nib`: 803 Objekte, 305 Connections, 26 `JRNSMenu` (JRKit = iTunes-Ära), `doFavorite:`/`doDislike:`, `doShuffle*`, `doRepeat*`, Rating-Submenüs.
- `MAPreferences.storyboardc`: 5 Szenen, `PrefsTabViewController` + `MusicGeneralPrefsViewController`, `MusicPlaybackPrefsViewController`, `MusicAdvancedPrefsViewController`, `FilesPrefsViewController`; moderne Controls (`NSSwitch`, `NSPathControl`, `NSStackView`).
- 308 lokalisierte UI-Strings (`UserInterface.strings`), u. a. `MENU_SHOW_LYRICS`, `MENU_ITEM_SWITCH_TO_MINI_PLAYER`.

## Weitere UI-Bausteine

- **Now Playing / MiniPlayer:** `FullWindowPlayer`, `SMMediaWindow`, `MediaWindowHandler`, `AlchemyAnimation`, `ReactionEffects`; eigene Appearance-Catalogs (`TSLImmersionAppearance.car`, `VolumeSliderAppearance.car`).
- **Lyrics:** Der Open-Source-LyricsX-Code ist einkompiliert – Modul `LyricsX` mit `SyncedLyricsViewController`, `SyncedLyricsLineLayer` (Wort/Silbe/Glyph), `LyricsOptionsManager`; Ressourcen unter `lyricsx.LyricsX.resources`. Übersetzung/Pronunciation-Strings vorhanden.
- **Visualizer:** separater XPC-View-Service (`VisualizerViewController.nib`, `VisualizerPlugInLocator`, `supportsOpenGLLayer`) – Legacy-Plug-in-Pfad bleibt erhalten.
- **Apple Intelligence:** `Playlist Playground` (eigene Strings, „BETA“-Capsule), `AutoMix`, Klasse `IntelligenceToolbox`.
- **Automatisierung:** `com.apple.Music.sdef` mit 26 Skriptklassen, AppIntents (`Metadata.appintents`, `SiriAppIntents.strings`).

## Umfang der Codebasis

939 definierte ObjC-Klassen, 211 ObjC-sichtbare Swift-Klassen (121 im Modul `Music`, u. a. 47 eingebettete Swift-Quellpfade wie `Music/BottomPlayerViewController.swift`, `Music/ItemTracklistSplitViewController.swift`), `MusicUI.framework` und `SwiftUI.framework` gelinkt, `NSHostingView`-Symbole vorhanden. Ein Teil der AMPDesktopUI-Komponenten trägt obfuskierte Namen (`P_<12 Hex>…`), z. B. `P_ADABCABEBFCDABCAMPCoverPickerViewController`.

## Grenzen der Untersuchung

- REA-native Provider nicht konfiguriert (`provider_unavailable`: Ghidra/IDA/Hopper fehlen) – keine Dekompilierung, keine Funktionsanalyse.
- AX-Baum nicht lesbar („osascript is not allowed assistive access“); Runtime-Beleg daher nur der Fenster-Screenshot.
- IB-Evidenz: `ev_4f4912f7…` (41 Dokumente dekodiert), Asset-Katalog: `ev_3238a708…`.
