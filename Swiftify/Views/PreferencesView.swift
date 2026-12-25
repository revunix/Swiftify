//
//  PreferencesView.swift
//  Swiftify
//
//  The settings window: a sidebar of destinations on the left, and on the right the chosen
//  pane as cards of rows, under a small toolbar that walks back and forth through them.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The settings window, after Aside's: a search field and grouped destinations in the sidebar,
/// a back-and-forward control above the pane's title, and one card per group of settings.
struct PreferencesView: View {
    var sessions: LoggedInSessions?
    var auth: AuthViewModel?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appTheme) private var theme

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
        .background {
            if let tint = theme.sidebarTint {
                tint.color
            }
        }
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
        case .audio:
            AudioEffectsSettingsView()
        case .integrations:
            IntegrationSettingsView()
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
        case .app: [.general, .appearance, .audio, .integrations, .playback, .updates]
        case .system: [.account, .shortcuts, .about]
        }
    }
}

private enum PreferencesSection: String, CaseIterable, Identifiable {
    case general, appearance, audio, integrations, playback, updates, account, shortcuts, about

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .account: "preferences.account"
        case .general: "preferences.general"
        case .appearance: "preferences.appearance"
        case .audio: "preferences.audio"
        case .integrations: "preferences.integrations"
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
        case .audio: "waveform"
        case .integrations: "square.stack.3d.up.fill"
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
        case .audio: .pink
        case .integrations: .teal
        case .playback: .purple
        case .updates: .teal
        case .shortcuts: .blue
        case .about: .orange
        }
    }

    var group: PreferencesGroup {
        switch self {
        case .account, .shortcuts, .about: .system
        case .general, .appearance, .audio, .integrations, .playback, .updates: .app
        }
    }

    /// Words a search may use for the pane, in German and English, since the sidebar's search
    /// matches them alongside the title.
    var keywords: String {
        switch self {
        case .account: "konto profil account profile abmelden sign out spotify konto"
        case .general: "allgemein sidebar seitenleiste covers titelbilder größe size cache"
        case .appearance: "darstellung erscheinungsbild hell dunkel automatisch light dark system theme design farben"
        case .audio: "audio equalizer eq klang effekte effects reverb echo spektrum spectrum bass treble höhen tiefen"
        case .integrations: "integrationen integrations discord rich presence proxy launch login anmeldung hotkeys tastenkürzel menu bar"
        case .playback: "wiedergabe canvas player qualität quality lossless equalizer"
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
    @AppStorage(ThemeChoice.storageKey) private var themeChoice: ThemeChoice = .defaultChoice
    @AppStorage(ThemeCSSParser.storageKey) private var customCSS = ""
    @Environment(\.colorScheme) private var colorScheme
    @State private var isImportingCSS = false
    @State private var importFailed = false

    private var resolvedTheme: AppTheme {
        .resolve(choice: themeChoice, accentChoice: accent, css: customCSS, colorScheme: colorScheme)
    }

    private var cssResult: ThemeCSSParseResult {
        ThemeCSSParser.parse(customCSS)
    }

    private var presetBinding: Binding<ThemePreset> {
        Binding(
            get: { themeChoice.preset },
            set: { preset in
                themeChoice = ThemeChoice(preset: preset, customAccentHex: themeChoice.customAccentHex)
            },
        )
    }

    private var customAccentBinding: Binding<Color> {
        Binding(
            get: { resolvedTheme.accent.color },
            set: { color in
                guard let hex = ThemeColor(color: color)?.hexString else { return }
                themeChoice = ThemeChoice(preset: themeChoice.preset, customAccentHex: hex)
            },
        )
    }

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

            SettingsSection("preferences.appearance.theme", footer: "preferences.appearance.theme.footer") {
                SettingsRow("preferences.appearance.theme") {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(64), spacing: 6), count: 4),
                        alignment: .trailing,
                        spacing: 8,
                    ) {
                        ForEach(ThemePreset.allCases) { preset in
                            ThemeSwatch(
                                preset: preset,
                                fallbackAccent: resolvedTheme.accent.color,
                                isSelected: preset == themeChoice.preset,
                                colorScheme: colorScheme,
                                action: { presetBinding.wrappedValue = preset },
                            )
                        }
                    }
                }

                SettingsDivider()

                SettingsRow(
                    "preferences.appearance.custom_accent",
                    subtitle: "preferences.appearance.custom_accent.detail",
                ) {
                    HStack(spacing: 8) {
                        ColorPicker(
                            "preferences.appearance.custom_accent",
                            selection: customAccentBinding,
                            supportsOpacity: false,
                        )
                        .labelsHidden()
                        .accessibilityLabel(Text("preferences.appearance.custom_accent"))

                        if themeChoice.customAccentHex != nil {
                            Button("preferences.appearance.custom_accent.reset") {
                                themeChoice = ThemeChoice(preset: themeChoice.preset, customAccentHex: nil)
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                        }
                    }
                }

                SettingsDivider()

                SettingsRow("preferences.appearance.theme.preview") {
                    ThemeLivePreview(theme: resolvedTheme)
                        .frame(width: 220, height: 92)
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

            SettingsSection("preferences.appearance.custom_css", footer: "preferences.appearance.custom_css.detail") {
                SettingsRow("preferences.appearance.custom_css.source") {
                    HStack(spacing: 8) {
                        Button("preferences.appearance.custom_css.import") {
                            isImportingCSS = true
                        }
                        Button("preferences.appearance.custom_css.reset") {
                            customCSS = ""
                            importFailed = false
                        }
                        .disabled(customCSS.isEmpty)
                    }
                    .controlSize(.small)
                }

                SettingsDivider()

                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        if customCSS.isEmpty {
                            Text(verbatim: ThemeCSSParser.sample)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $customCSS)
                            .font(.system(size: 11, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(4)
                            .frame(minHeight: 116)
                            .accessibilityLabel(Text("preferences.appearance.custom_css"))
                    }
                    .background(
                        Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous),
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }

                    if importFailed || !cssResult.issues.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            if importFailed {
                                issueRow { Text("preferences.appearance.custom_css.import_failed") }
                            }
                            ForEach(Array(cssResult.issues.prefix(5).enumerated()), id: \.offset) { _, issue in
                                issueRow { issueText(issue) }
                            }
                        }
                    }
                }
                .padding(.horizontal, SettingsStyle.rowInset)
                .padding(.vertical, 10)
            }
        }
        .fileImporter(
            isPresented: $isImportingCSS,
            allowedContentTypes: [UTType(filenameExtension: "css") ?? .plainText, .plainText],
            allowsMultipleSelection: false,
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let accessing = url.startAccessingSecurityScopedResource()
                defer {
                    if accessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                if let data = try? Data(contentsOf: url),
                   let text = String(data: data, encoding: .utf8)
                {
                    customCSS = text
                    importFailed = false
                } else {
                    importFailed = true
                }
            case .failure:
                importFailed = true
            }
        }
    }

    private func issueRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
            content()
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.orange)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func issueText(_ issue: ThemeCSSIssue) -> some View {
        switch issue {
        case .tooLong:
            Text("preferences.appearance.custom_css.too_long")
        case .unterminatedComment:
            Text("preferences.appearance.custom_css.syntax")
        case .unsafeContent:
            Text("preferences.appearance.custom_css.unsafe")
        case .invalidValue(let property):
            Text("preferences.appearance.custom_css.invalid \(property)")
        }
    }
}

/// One theme's miniature window in the theme picker.
private struct ThemeSwatch: View {
    let preset: ThemePreset
    let fallbackAccent: Color
    let isSelected: Bool
    let colorScheme: ColorScheme
    let action: () -> Void

    private var palette: ThemePalette {
        preset.palette
    }

    private var accent: Color {
        palette.accent?.color ?? fallbackAccent
    }

    private var baseTop: Color {
        colorScheme == .dark ? Color(white: 0.32) : Color(white: 0.95)
    }

    private var baseBottom: Color {
        colorScheme == .dark ? Color(white: 0.16) : Color(white: 0.80)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    shape
                        .fill(LinearGradient(colors: [baseTop, baseBottom], startPoint: .top, endPoint: .bottom))

                    if !palette.backdropTop.isClear || !palette.backdropBottom.isClear {
                        shape.fill(
                            LinearGradient(
                                colors: [palette.backdropTop.color, palette.backdropBottom.color],
                                startPoint: .top,
                                endPoint: .bottom,
                            ),
                        )
                    }

                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(palette.sidebarTint?.color ?? Color.primary.opacity(0.10))
                            .frame(width: 15)
                        VStack(alignment: .leading, spacing: 3) {
                            Capsule()
                                .fill(accent)
                                .frame(width: 18, height: 3)
                            Capsule()
                                .fill(Color.primary.opacity(0.35))
                                .frame(width: 22, height: 2)
                        }
                        .padding(.leading, 5)
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: 54, height: 32)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(Color.primary.opacity(0.12)),
                        lineWidth: isSelected ? 1.5 : 0.75,
                    )
                }

                Text(preset.titleKey)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(width: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(preset.titleKey))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The live preview of the resolved theme, including custom accent and CSS overrides.
private struct ThemeLivePreview: View {
    let theme: AppTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let dark = theme.isDarkSurface(for: colorScheme)
        let primary = theme.primaryTextColor(for: colorScheme)
        let secondary = theme.secondaryTextColor(for: colorScheme)

        ZStack {
            shape.fill(
                LinearGradient(
                    colors: dark
                        ? [Color(white: 0.24), Color(white: 0.10)]
                        : [Color(white: 0.96), Color(white: 0.84)],
                    startPoint: .top,
                    endPoint: .bottom,
                ),
            )

            if !theme.backdropTop.isClear || !theme.backdropBottom.isClear {
                shape.fill(
                    LinearGradient(
                        colors: [theme.backdropTop.color, theme.backdropBottom.color],
                        startPoint: .top,
                        endPoint: .bottom,
                    ),
                )
            }

            if theme.glassDarkness > 0 {
                shape.fill(Color.black.opacity(theme.glassDarkness * 0.42))
            }

            if let tint = theme.glassTint {
                shape.fill(tint.color)
            }

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 2) {
                        ForEach(0 ..< 3, id: \.self) { _ in
                            Circle()
                                .fill(primary.opacity(0.45))
                                .frame(width: 2.5, height: 2.5)
                        }
                    }
                    Capsule()
                        .fill(theme.accent.color)
                        .frame(width: 22, height: 4)
                    Capsule()
                        .fill(primary.opacity(0.35))
                        .frame(width: 17, height: 3)
                }
                .padding(8)
                .frame(width: 56)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(theme.sidebarTint?.color ?? Color.clear)

                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: "Swiftify")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(primary)
                    Text(verbatim: "Now playing")
                        .font(.system(size: 9.5))
                        .foregroundStyle(secondary)
                    HStack(spacing: 4) {
                        Capsule()
                            .fill(theme.accent.color)
                            .frame(width: 46, height: 8)
                        Capsule()
                            .fill(secondary)
                            .frame(width: 24, height: 8)
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("preferences.appearance.theme.preview"))
    }
}

// MARK: - Playback

/// What this Mac shows while playing: Spotify Canvas.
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

            NativePlayerSettingsSection()
        }
    }
}

/// The native player's streaming quality. Stored locally, and applied from the next track on.
private struct NativePlayerSettingsSection: View {
    @AppStorage("nativeAudioQuality") private var nativeQualityRaw = AudioQuality.automatic.rawValue

    private var quality: AudioQuality {
        AudioQuality(rawValue: nativeQualityRaw) ?? .automatic
    }

    var body: some View {
        SettingsSection("native.playback.section", footer: "native.playback.footer") {
            SettingsRow("soloist.quality") {
                Menu {
                    ForEach(AudioQuality.allCases, id: \.self) { option in
                        Button {
                            nativeQualityRaw = option.rawValue
                            SpotifyPlayer.setNativeAudioQuality(option)
                        } label: {
                            if option == quality {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    SettingsMenuLabel(title: quality.title)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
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
                Text(verbatim: "PlayPlay")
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
