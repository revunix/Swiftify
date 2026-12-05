//
//  PreferencesView.swift
//  Swiftify
//
//  The settings window: a sidebar of destinations on the left, and on the right the chosen
//  pane as cards of rows, under a small toolbar that walks back and forth through them.
//

import AppKit
import SwiftUI

/// The settings window, after Aside's: a search field and grouped destinations in the sidebar,
/// a back-and-forward control above the pane's title, and one card per group of settings.
struct PreferencesView: View {
    var sessions: LoggedInSessions?
    var auth: AuthViewModel?

    @Environment(\.colorScheme) private var colorScheme

    @State private var history: [PreferencesSection] = [Self.initialSection]
    @State private var historyIndex = 0
    @State private var search = ""

    /// The pane the window opens on. Normally General; a debug run can ask for another, so a
    /// check can land on it without clicking through the sidebar.
    private static var initialSection: PreferencesSection {
        #if DEBUG
            if let name = ProcessInfo.processInfo.environment["SPOTIFLY_DEBUG_SETTINGS"],
               let section = PreferencesSection(rawValue: name)
            {
                return section
            }
        #endif
        return .general
    }

    private var section: PreferencesSection {
        history[historyIndex]
    }

    private var profile: UserProfile? {
        sessions?.current?.store.userProfile
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(width: 1)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                toolbar
                page
                    .id(section)
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .animation(.easeInOut(duration: 0.14), value: section)
        .frame(minWidth: 700, idealWidth: 760, minHeight: 520, idealHeight: 640)
        // The window itself is cleared to the desktop, so the settings sit on the system's glass
        // rather than on a painted panel; the black is a tint, not an opaque background.
        .background { WindowGlassBackground() }
        .background { WindowChromeConfigurator(isMovableByBackground: true) }
        .ignoresSafeArea(.container, edges: .top)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            // The traffic lights live here, over the sidebar.
            Color.clear
                .frame(height: 36)

            searchField
                .padding(.horizontal, 14)
                .padding(.bottom, 14)

            ScrollView {
                VStack(spacing: 1) {
                    if search.isEmpty {
                        ForEach(PreferencesGroup.app.sections) { item in
                            sectionRow(item)
                        }

                        groupHeader(.system)

                        ForEach(PreferencesGroup.system.sections) { item in
                            sectionRow(item)
                        }
                    } else {
                        searchResults
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 18)
            }
        }
        .frame(width: SettingsStyle.sidebarWidth)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("preferences.search", text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 12))

            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("preferences.search.clear"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .glassEffect(
            .regular.tint(colorScheme == .dark ? Color.black.opacity(0.16) : Color.white.opacity(0.12)),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous),
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.10 : 0.45), lineWidth: 0.5)
        }
    }

    private func sectionRow(_ item: PreferencesSection) -> some View {
        PreferencesSidebarRow(item: item, isSelected: item == section) {
            select(item)
        }
    }

    private func groupHeader(_ group: PreferencesGroup) -> some View {
        Text(group.title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var searchResults: some View {
        let matches = PreferencesSection.allCases.filter { matches($0, search) }

        if matches.isEmpty {
            Text("preferences.search.none")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.top, 6)
        } else {
            ForEach(matches) { item in
                PreferencesSidebarRow(item: item, isSelected: false, showsGroup: true) {
                    search = ""
                    select(item)
                }
            }
        }
    }

    /// Title, group and the German and English words a search is likely to use.
    private func matches(_ item: PreferencesSection, _ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let haystack = [
            String(localized: item.title),
            String(localized: item.group.title),
            item.keywords,
        ].joined(separator: " ")
        return haystack.localizedStandardContains(query)
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        ZStack {
            Text(section.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 0) {
                historyButton("chevron.backward", help: "preferences.back", enabled: historyIndex > 0) {
                    historyIndex -= 1
                }

                Rectangle()
                    .fill(Color.primary.opacity(0.09))
                    .frame(width: 1, height: 12)

                historyButton("chevron.forward", help: "preferences.forward", enabled: historyIndex < history.count - 1) {
                    historyIndex += 1
                }
            }
            .fixedSize()
            .glassEffect(
                .regular
                    .tint(colorScheme == .dark ? Color.white.opacity(0.04) : Color.white.opacity(0.12))
                    .interactive(),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous),
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(.white.opacity(colorScheme == .dark ? 0.10 : 0.45), lineWidth: 0.5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 16)
        }
        .frame(height: 36)
        .padding(.top, 6)
    }

    private func historyButton(
        _ symbol: String,
        help: LocalizedStringKey,
        enabled: Bool,
        action: @escaping () -> Void,
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(enabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                .frame(width: 27, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(Text(help))
    }

    // MARK: - Navigation

    private func select(_ item: PreferencesSection) {
        guard item != section else { return }
        history.removeSubrange((historyIndex + 1) ..< history.count)
        history.append(item)
        historyIndex = history.count - 1
    }

    // MARK: - Pages

    @ViewBuilder
    private var page: some View {
        switch section {
        case .account:
            AccountSettingsView(profile: profile, auth: auth)
        case .general:
            GeneralSettingsView(profile: profile) {
                select(.account)
            }
        case .appearance:
            AppearanceSettingsView()
        case .playback:
            PlaybackSettingsView()
        case .updates:
            UpdatesSettingsView()
        case .shortcuts:
            ShortcutsSettingsView()
        case .about:
            AboutSettingsView()
        }
    }
}

/// A destination in the sidebar: a coloured squircle, its name, and the card-like selection
/// the system's settings use.
private struct PreferencesSidebarRow: View {
    let item: PreferencesSection
    let isSelected: Bool
    var showsGroup = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SettingsSquircleBadge(symbol: item.icon, color: item.color, size: 20)

                Text(item.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)

                Spacer(minLength: 0)

                if showsGroup {
                    Text(item.group.title)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if isSelected {
                    shape
                        .glassEffect(
                            .regular
                                .tint(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.16))
                                .interactive(),
                            in: shape,
                        )
                        .overlay {
                            shape.strokeBorder(.white.opacity(colorScheme == .dark ? 0.10 : 0.45), lineWidth: 0.5)
                        }
                } else if isHovering {
                    shape.fill(Color.primary.opacity(0.045))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private enum PreferencesGroup: String, CaseIterable, Identifiable {
    case app, system

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .app: "preferences.group.app"
        case .system: "preferences.group.system"
        }
    }

    var sections: [PreferencesSection] {
        switch self {
        case .app: [.general, .appearance, .playback, .updates]
        case .system: [.account, .shortcuts, .about]
        }
    }
}

private enum PreferencesSection: String, CaseIterable, Identifiable {
    case general, appearance, playback, updates, account, shortcuts, about

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .account: "preferences.account"
        case .general: "preferences.general"
        case .appearance: "preferences.appearance"
        case .playback: "preferences.playback"
        case .updates: "preferences.updates"
        case .shortcuts: "preferences.shortcuts"
        case .about: "preferences.about"
        }
    }

    var icon: String {
        switch self {
        case .account: "person.crop.circle.fill"
        case .general: "gearshape.fill"
        case .appearance: "paintpalette.fill"
        case .playback: "speaker.wave.3.fill"
        case .updates: "arrow.triangle.2.circlepath.circle.fill"
        case .shortcuts: "command"
        case .about: "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .account: .green
        case .general: .gray
        case .appearance: .indigo
        case .playback: .purple
        case .updates: .teal
        case .shortcuts: .blue
        case .about: .orange
        }
    }

    var group: PreferencesGroup {
        switch self {
        case .account, .shortcuts, .about: .system
        case .general, .appearance, .playback, .updates: .app
        }
    }

    /// Words a search may use for the pane, in German and English, since the sidebar's search
    /// matches them alongside the title.
    var keywords: String {
        switch self {
        case .account: "konto profil account profile abmelden sign out spotify konto"
        case .general: "allgemein sidebar seitenleiste covers titelbilder größe size cache"
        case .appearance: "darstellung erscheinungsbild hell dunkel automatisch light dark system theme design farben"
        case .playback: "wiedergabe canvas soloist player qualität quality lossless equalizer"
        case .updates: "updates update aktualisieren aktualisierung version build sparkle github releases"
        case .shortcuts: "tastenkürzel shortcuts tasten keyboard menü"
        case .about: "über about version lizenz licence entwickler credits"
        }
    }
}

// MARK: - Account

/// The signed-in account, and the one action that changes it: signing out on this Mac.
private struct AccountSettingsView: View {
    let profile: UserProfile?
    let auth: AuthViewModel?

    @State private var isConfirmingSignOut = false

    var body: some View {
        SettingsPage {
            if let profile {
                SettingsSection("preferences.account.profile") {
                    HStack(spacing: 14) {
                        ProfileAvatarView(userProfile: profile, size: 56)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(profile.displayName)
                                .font(.system(size: 16, weight: .semibold))
                                .lineLimit(1)
                            Text("preferences.account.subtitle")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 12)

                        if let url = profile.externalUrl.flatMap(URL.init(string:)) {
                            Button {
                                NSWorkspace.shared.open(url)
                            } label: {
                                Label("preferences.account.open", systemImage: "arrow.up.right")
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(16)
                }
            } else {
                SettingsSection("preferences.account.profile") {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.dashed")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("preferences.account.signed_out")
                                .font(.system(size: 13, weight: .semibold))
                            Text("preferences.account.signed_out.hint")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                }
            }

            SettingsSection("preferences.account.session", footer: "preferences.account.session.footer") {
                SettingsRow("preferences.account.status") {
                    Label("preferences.account.active", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                }

                SettingsDivider()

                SettingsRow("preferences.account.sign_out", subtitle: "preferences.account.sign_out.detail") {
                    Button("preferences.account.sign_out", role: .destructive) {
                        isConfirmingSignOut = true
                    }
                    .controlSize(.small)
                    .disabled(auth == nil || profile == nil)
                }
            }
        }
        .confirmationDialog(
            "preferences.account.sign_out.confirm",
            isPresented: $isConfirmingSignOut,
            titleVisibility: .visible,
        ) {
            Button("preferences.account.sign_out", role: .destructive) {
                Task { await auth?.logout() }
            }
            Button("action.cancel", role: .cancel) {}
        } message: {
            Text("preferences.account.sign_out.message")
        }
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    let profile: UserProfile?
    let openAccount: () -> Void

    @AppStorage("sidebarPlaylistCoverSize") private var sidebarCoverSize = 20.0
    @AppStorage("startpageTopTracksRange") private var topContentRange: TopContentRange = .mid
    @State private var playlistCache = PlaylistCache.shared
    @State private var isHoveringAccount = false

    var body: some View {
        SettingsPage {
            SettingsSection {
                accountRow
            }

            SettingsSection("preferences.sidebar", footer: "preferences.sidebar.covers.footer") {
                SettingsMenuRow(
                    title: "preferences.sidebar.covers",
                    subtitle: "preferences.sidebar.covers.detail",
                    options: [0.0, 16, 20, 24],
                    optionTitle: coverTitle,
                    selection: $sidebarCoverSize,
                )
            }

            SettingsSection("preferences.home") {
                SettingsMenuRow(
                    title: "preferences.home.range",
                    subtitle: "preferences.home.range.detail",
                    options: TopContentRange.allCases,
                    optionTitle: rangeTitle,
                    selection: $topContentRange,
                )
            }

            SettingsSection("preferences.cache", footer: "preferences.cache.footer") {
                SettingsRow("preferences.cache.playlists", subtitle: "preferences.cache.playlists.detail") {
                    HStack(spacing: 10) {
                        Text(cacheSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Button("preferences.cache.clear", role: .destructive) {
                            playlistCache.clear()
                        }
                        .controlSize(.small)
                        .disabled(playlistCache.entries.isEmpty)
                    }
                }
            }
        }
    }

    /// The profile, as the first card of the pane, with the way to everything the account can
    /// do behind it.
    private var accountRow: some View {
        Button(action: openAccount) {
            HStack(spacing: 10) {
                ProfileAvatarView(userProfile: profile, size: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text(profile?.displayName ?? String(localized: "preferences.account.signed_out"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(profile == nil ? "preferences.account.signed_out.hint" : "preferences.account.subtitle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                Text("preferences.account.manage")
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, SettingsStyle.rowInset)
            .padding(.vertical, 9)
            .frame(minHeight: 46)
            .background(isHoveringAccount ? Color.primary.opacity(0.045) : Color.clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHoveringAccount = $0 }
    }

    private func coverTitle(_ size: Double) -> LocalizedStringKey {
        switch size {
        case 0: "preferences.sidebar.covers.hidden"
        case 16: "preferences.sidebar.covers.small"
        case 24: "preferences.sidebar.covers.large"
        default: "preferences.sidebar.covers.medium"
        }
    }

    private func rangeTitle(_ range: TopContentRange) -> LocalizedStringKey {
        switch range {
        case .short: "home.range.short"
        case .mid: "home.range.mid"
        case .long: "home.range.long"
        }
    }

    private var cacheSummary: String {
        let size = Int64(playlistCache.sizeInBytes).formatted(.byteCount(style: .file))
        return String(localized: "preferences.cache.summary \(playlistCache.entries.count) \(size)")
    }
}

// MARK: - Appearance

private struct AppearanceSettingsView: View {
    @AppStorage(AppearanceMode.storageKey) private var mode: AppearanceMode = .system
    @AppStorage(AccentChoice.storageKey) private var accent: AccentChoice = .system
    @AppStorage(AppFontDesign.storageKey) private var typeface: AppFontDesign = .system
    @AppStorage("trueBlackBackground") private var trueBlack = false
    @AppStorage(WindowGlassStyle.transparencyKey) private var glassTransparency = WindowGlassStyle.defaultTransparency

    var body: some View {
        SettingsPage {
            SettingsSection("preferences.appearance", footer: "preferences.appearance.footer") {
                SettingsRow("preferences.appearance.mode") {
                    HStack(spacing: 6) {
                        ForEach(AppearanceMode.allCases) { option in
                            SettingsChoiceCard(
                                title: option.titleKey,
                                isSelected: option == mode,
                                action: {
                                    mode = option
                                    option.apply()
                                },
                            ) {
                                AppearanceWindowPreview(mode: option)
                            }
                        }
                    }
                }
            }

            SettingsSection("preferences.appearance.style") {
                SettingsMenuRow(
                    title: "preferences.appearance.accent",
                    options: AccentChoice.allCases,
                    optionTitle: \.titleKey,
                    selection: $accent,
                )

                SettingsDivider()

                SettingsMenuRow(
                    title: "preferences.appearance.typeface",
                    options: AppFontDesign.allCases,
                    optionTitle: \.titleKey,
                    selection: $typeface,
                )

                SettingsDivider()

                SettingsToggleRow(
                    title: "preferences.appearance.true_black",
                    subtitle: "preferences.appearance.true_black.detail",
                    isOn: $trueBlack,
                )
            }

            SettingsSection("preferences.appearance.window", footer: "preferences.appearance.transparency.footer") {
                SettingsRow(
                    "preferences.appearance.transparency",
                    subtitle: "preferences.appearance.transparency.detail",
                ) {
                    HStack(spacing: 10) {
                        Slider(value: $glassTransparency, in: 0 ... 1, step: 0.05)
                            .frame(width: 150)
                            .controlSize(.small)
                            .accessibilityLabel(Text("preferences.appearance.transparency"))

                        Text(glassTransparency, format: .percent.precision(.fractionLength(0)))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }
}

// MARK: - Playback

/// What plays on this Mac: Spotify's Soloist, the only player, and its key.
private struct PlaybackSettingsView: View {
    @AppStorage("showTrackCanvas") private var showTrackCanvas = true

    var body: some View {
        SettingsPage {
            SettingsSection("preferences.playback.now_playing") {
                SettingsToggleRow(
                    title: "preferences.playback.canvas",
                    subtitle: "preferences.playback.canvas.detail",
                    isOn: $showTrackCanvas,
                )
            }

            SoloistSettingsSection()
            SoundSettingsSection()
        }
    }
}

/// What Soloist plays with: Spotify's own normalization and equalizer, the two settings its
/// mobile app edits on the same service. Both are stored on the device, so they survive a
/// restart of the app and apply from the next track.
private struct SoundSettingsSection: View {
    private let engine = SoloistEngine.shared

    var body: some View {
        // Read once here, so this page sees the values arrive and the switches are drawn from
        // what Spotify has rather than from the moment they first appeared.
        let sound = engine.deviceSound

        return SettingsSection("soloist.sound", footer: "soloist.sound.footer") {
            VStack(alignment: .leading, spacing: 0) {
                SoundToggle(
                    title: "soloist.sound.normalize",
                    subtitle: "soloist.sound.normalize.detail",
                    value: sound?.normalize ?? false,
                    enabled: sound != nil,
                ) { isOn in
                    await engine.setNormalize(isOn)
                }

                SettingsDivider()

                SoundToggle(
                    title: "soloist.sound.equalizer",
                    subtitle: "soloist.sound.equalizer.detail",
                    value: sound?.equalizerEnabled ?? false,
                    enabled: sound != nil,
                ) { isOn in
                    await engine.setEqualizerEnabled(isOn)
                }

                if sound?.equalizerEnabled == true {
                    SettingsDivider()

                    VStack(spacing: 10) {
                        ForEach(0 ..< 6, id: \.self) { band in
                            EqualizerBandRow(band: band)
                        }
                    }
                    .padding(.horizontal, SettingsStyle.rowInset)
                    .padding(.vertical, 10)
                }
            }
        }
        .task(id: engine.deviceId) {
            await engine.loadDeviceSound()
        }
    }
}

/// A switch that shows Spotify's value and flips at once: the write is asynchronous, and a
/// toggle bound straight to it would read its old value back before the write had run and snap
/// to the position it started from.
private struct SoundToggle: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    /// What Spotify has. A write that fails comes back as another value, which resets the switch.
    let value: Bool
    let enabled: Bool
    let set: (Bool) async -> Void

    @State private var isOn: Bool

    init(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        value: Bool,
        enabled: Bool,
        set: @escaping (Bool) async -> Void,
    ) {
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.enabled = enabled
        self.set = set
        _isOn = State(initialValue: value)
    }

    var body: some View {
        SettingsToggleRow(
            title: title,
            subtitle: subtitle,
            isOn: Binding(
                get: { isOn },
                set: { new in
                    isOn = new
                    Task { await set(new) }
                },
            ),
        )
        .disabled(!enabled)
        .onChange(of: value) { _, new in
            isOn = new
        }
    }
}

private struct EqualizerBandRow: View {
    let band: Int

    @State private var gain: Double = 0
    private let engine = SoloistEngine.shared

    private static let names: [LocalizedStringKey] = [
        "soloist.sound.band.low_shelf",
        "soloist.sound.band.low_peak",
        "soloist.sound.band.low_mid",
        "soloist.sound.band.high_mid",
        "soloist.sound.band.high_peak",
        "soloist.sound.band.high_shelf",
    ]

    /// The band's gain in dB, as Spotify stores it.
    private static func shown(_ stored: Float?) -> Double {
        Double(stored ?? 0)
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(Self.names[band])
                .frame(width: 92, alignment: .leading)

            Slider(value: $gain, in: -12 ... 12, step: 0.5) { isEditing in
                guard !isEditing else { return }
                Task { await engine.setEqualizerGain(Float(gain), band: band) }
            }

            Text(verbatim: String(format: "%+.1f dB", gain))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
        }
        .onAppear { gain = Self.shown(engine.deviceSound?.equalizerGains[band]) }
        .onChange(of: engine.deviceSound) { _, sound in
            guard let sound, sound.equalizerGains.indices.contains(band) else { return }
            gain = Self.shown(sound.equalizerGains[band])
        }
    }
}

/// Spotify's Soloist as this Mac's player: the key, the download, and where it stands
/// (`SoloistEngine`), with the build it runs and how long that has left. Once set up, the key
/// shows as saved, never as itself, and Change opens the field again: a new key restarts
/// Soloist with it.
private struct SoloistSettingsSection: View {
    @AppStorage(SoloistEngine.setUpKey) private var isSetUp = false
    @State private var key = ""
    @State private var isChangingKey = false
    private let engine = SoloistEngine.shared

    var body: some View {
        SettingsSection("Spotify Soloist", footer: "soloist.footer") {
            VStack(alignment: .leading, spacing: 0) {
                if isSetUp {
                    SettingsRow("soloist.status") {
                        Text(statusText)
                            .font(.system(size: 12))
                            .foregroundStyle(isFailed ? Color.red : Color.secondary)
                    }
                    SettingsDivider()
                }

                if !editsKey {
                    SettingsRow("soloist.key") {
                        HStack(spacing: 8) {
                            Text("soloist.key_saved")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Button("soloist.edit_key") { isChangingKey = true }
                                .controlSize(.small)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            SecureField("soloist.key", text: $key)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .frame(maxWidth: 320)

                            if isChangingKey {
                                Button("action.cancel") {
                                    key = ""
                                    isChangingKey = false
                                }
                                .controlSize(.small)
                            }
                            Button(isSetUp ? "soloist.change_key" : "soloist.use") {
                                let entered = key
                                key = ""
                                isChangingKey = false
                                Task { await engine.choose(key: entered) }
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Spacer(minLength: 8)
                        }

                        Link("soloist.get_key", destination: URL(string: "https://developer.spotify.com/dashboard/soloist")!)
                            .font(.system(size: 11))
                    }
                    .padding(.horizontal, SettingsStyle.rowInset)
                    .padding(.vertical, 10)
                }

                if isSetUp, let build = engine.build {
                    SettingsDivider()

                    SettingsRow("soloist.version") {
                        HStack(spacing: 8) {
                            if engine.isReinstalling {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(verbatim: build.version)
                                .font(.system(size: 12).monospaced())
                                .foregroundStyle(.secondary)
                            Button("soloist.reinstall") {
                                Task { await engine.reinstall() }
                            }
                            .controlSize(.small)
                            .disabled(engine.isReinstalling || engine.status == .installing || engine.status == .starting)
                        }
                    }

                    if let reinstallError = engine.reinstallError {
                        Text(verbatim: reinstallError)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, SettingsStyle.rowInset)
                            .padding(.bottom, 6)
                    }

                    SettingsRow("soloist.validity") {
                        Text("soloist.validity_value \(Self.daysLeft(until: build.expires)) \(build.expires.formatted(date: .abbreviated, time: .omitted))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                if let deviceId = engine.readyDeviceId {
                    SettingsDivider()
                    SettingsRow("soloist.quality") {
                        QualityPicker()
                    }
                    .task(id: deviceId) { await engine.loadAudioQuality() }
                }
            }
        }
    }

    /// "89 days": a build runs for 90 days, and Swiftify renews it in its last 30.
    private static func daysLeft(until expiry: Date) -> String {
        dayFormatter.string(from: Date(), to: max(expiry, Date())) ?? ""
    }

    private static let dayFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day]
        formatter.unitsStyle = .full
        return formatter
    }()

    /// The field shows until a key is set up, while the user changes it, and while Soloist has
    /// failed, since its errors ask for the key again.
    private var editsKey: Bool {
        !isSetUp || isChangingKey || isFailed
    }

    private var isFailed: Bool {
        if case .failed = engine.status {
            true
        } else {
            false
        }
    }

    private var statusText: String {
        switch engine.status {
        case .off: String(localized: "soloist.status.off")
        case .installing: String(localized: "soloist.status.installing")
        case .starting: String(localized: "soloist.status.starting")
        case .waitingForPairing: String(localized: "soloist.status.pairing")
        case .ready where PlayerModel.shared.isPlayingHere: String(localized: "soloist.status.playing")
        case .ready: String(localized: "soloist.status.ready")
        case let .failed(message): message
        }
    }
}

/// The quality Spotify streams to Soloist at. Spotify stores it for the device, as the phone's
/// Settings → Media quality does, and Soloist takes it from the next song on. Empty until read.
private struct QualityPicker: View {
    private let engine = SoloistEngine.shared

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Menu {
                ForEach(AudioQuality.allCases, id: \.self) { quality in
                    Button {
                        Task { await engine.setAudioQuality(quality) }
                    } label: {
                        if quality == engine.audioQuality {
                            Label(quality.title, systemImage: "checkmark")
                        } else {
                            Text(quality.title)
                        }
                    }
                }
            } label: {
                if let quality = engine.audioQuality {
                    SettingsMenuLabel(title: quality.title)
                } else {
                    SettingsMenuLabel(title: "soloist.quality")
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(engine.audioQuality == nil)

            if let error = engine.audioQualityError {
                Text(verbatim: error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            } else {
                Text("soloist.quality.next_song")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Updates

/// The Updates page: what is installed, a check on demand, and Sparkle's two automatic
/// choices. The feed is the appcast `release.sh` publishes with each GitHub release.
private struct UpdatesSettingsView: View {
    private var updater: UpdaterModel {
        .shared
    }

    var body: some View {
        SettingsPage {
            SettingsSection("preferences.updates.installed", footer: "preferences.updates.footer") {
                SettingsRow("preferences.updates.version", subtitle: "preferences.updates.version.detail") {
                    HStack(spacing: 8) {
                        SettingsPill(verbatim: "v\(DeviceInfo.appVersion)")
                        Text(verbatim: "Build \(DeviceInfo.appBuild)")
                            .font(.system(size: 11).monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsDivider()

                SettingsRow("preferences.updates.check", subtitle: "preferences.updates.check.detail") {
                    Button("preferences.updates.check_now") {
                        updater.checkForUpdates()
                    }
                    .controlSize(.small)
                    .disabled(!updater.canCheckForUpdates)
                }
            }

            SettingsSection("preferences.updates.automatic") {
                SettingsToggleRow(
                    title: "preferences.updates.automatically_check",
                    subtitle: "preferences.updates.automatically_check.detail",
                    isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 },
                    ),
                )

                SettingsDivider()

                SettingsToggleRow(
                    title: "preferences.updates.automatically_download",
                    subtitle: "preferences.updates.automatically_download.detail",
                    isOn: Binding(
                        get: { updater.automaticallyDownloadsUpdates },
                        set: { updater.automaticallyDownloadsUpdates = $0 },
                    ),
                )
            }
        }
    }
}

// MARK: - Shortcuts

/// The app's shortcuts, read-only, from the table the menus bind (`AppShortcut`).
private struct ShortcutsSettingsView: View {
    var body: some View {
        SettingsPage {
            SettingsSection("preferences.shortcuts", footer: "preferences.shortcuts.footer") {
                ForEach(Array(AppShortcut.allCases.enumerated()), id: \.element) { index, shortcut in
                    if index > 0 {
                        SettingsDivider()
                    }
                    SettingsRow(shortcut.title) {
                        SettingsKeycap(glyphs: shortcut.glyphs)
                    }
                }
            }
        }
    }
}

// MARK: - About

/// The About page: the app's identity over its icon, the developer and what the app is built
/// on, and the independence notice at the foot.
private struct AboutSettingsView: View {
    @Environment(\.appAccent) private var accent

    var body: some View {
        SettingsPage {
            heroIdentityCard

            developerCard
            componentsCard

            independenceCard
        }
    }

    private var heroIdentityCard: some View {
        SettingsSection {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 60, height: 60)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("app.name")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)
                        SettingsPill(verbatim: "v\(DeviceInfo.appVersion)", color: accent)
                    }

                    Text("about.tagline")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Link(destination: URL(string: "https://github.com/revunix/Swiftify")!) {
                        Text(verbatim: "github.com/revunix/Swiftify")
                            .font(.system(size: 11))
                            .foregroundStyle(.tint)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
        }
    }

    private var developerCard: some View {
        SettingsSection("about.developer") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    DeveloperPortrait()

                    VStack(alignment: .leading, spacing: 3) {
                        Link(destination: URL(string: "https://github.com/revunix")!) {
                            HStack(spacing: 5) {
                                Text(verbatim: "Alexander")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(verbatim: "@revunix")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tint)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tint)
                            }
                        }
                        .buttonStyle(.plain)

                        Text("about.developer.tagline")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SettingsStyle.rowInset)
                .padding(.vertical, 12)

                SettingsDivider()

                SettingsRow("about.developer.original") {
                    Link(destination: URL(string: "https://github.com/ralph")!) {
                        HStack(spacing: 4) {
                            Text("about.developer.original_value")
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tint)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var componentsCard: some View {
        SettingsSection("about.components", accessory: {
            SettingsPill(text: "about.license")
        }, content: {
            SettingsRow("about.components.playback") {
                Text(verbatim: "Soloist")
                    .font(.system(size: 12).monospaced())
                    .foregroundStyle(.secondary)
            }

            SettingsDivider()

            SettingsRow("about.components.connect") {
                Text(verbatim: "librespot")
                    .font(.system(size: 12).monospaced())
                    .foregroundStyle(.secondary)
            }
        })
    }

    private var independenceCard: some View {
        SettingsSection("about.independence") {
            VStack(alignment: .leading, spacing: 10) {
                Text("about.independence.body")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                Divider()

                Text("about.independence.footnote")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }
}

/// The developer's GitHub portrait, with the person symbol until, or instead of, it arriving.
private struct DeveloperPortrait: View {
    private static let url = URL(
        string: "https://www.gravatar.com/avatar/f163b408cf74e04d857c250fb31a67a81ba22f4706ba5a7fca4eaee9b4ad8ced?s=192&d=identicon",
    )!

    var body: some View {
        RetryingAsyncImage(url: Self.url, displayPoints: 44) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
        .accessibilityLabel(Text("about.developer.portrait"))
    }
}
