//
//  PreferencesView.swift
//  Swiftify
//
//  The settings window: Account, General, Appearance, Playback, Shortcuts and About
//

import AppKit
import SwiftUI

/// The settings window, as OrangeFlix's: an account card at the top of the sidebar, grouped
/// panes with squircle badges below, and cards on the right. Only what the app acts on is
/// offered — the handoff's offline cache, Dock and notification switches, volume levelling and
/// Autoplay have nothing behind them here.
struct PreferencesView: View {
    var sessions: LoggedInSessions?
    var auth: AuthViewModel?

    @State private var section: PreferencesSection? = .general
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var search = ""

    private var profile: UserProfile? {
        sessions?.current?.store.userProfile
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(236)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            page
                .navigationTitle(Text((section ?? .general).title))
                .navigationSplitViewColumnWidth(min: 360, ideal: 420, max: .infinity)
        }
        .toolbar(removing: .sidebarToggle)
        // A settings window has nowhere to put a hidden sidebar back: there is no toggle by
        // design, so a collapse, which the divider or ⌃⌘S can still ask for, is undone here.
        .onChange(of: columnVisibility) { _, visibility in
            if visibility != .all {
                columnVisibility = .all
            }
        }
        .frame(minWidth: 600, idealWidth: 620, minHeight: 520, idealHeight: 610)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $section) {
            accountRow

            if search.isEmpty {
                ForEach(PreferencesGroup.allCases) { group in
                    Section(group.title) {
                        ForEach(group.sections) { item in
                            sidebarRow(item)
                        }
                    }
                }
            } else {
                let matches = PreferencesSection.allCases.filter { matches($0, search) }
                if matches.isEmpty {
                    Text("preferences.search.none")
                        .foregroundStyle(.secondary)
                } else {
                    Section("preferences.search.results") {
                        ForEach(matches) { item in
                            resultRow(item)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: Text("preferences.search"))
        .onSubmit(of: .search) {
            if let first = PreferencesSection.allCases.first(where: { matches($0, search) }) {
                section = first
            }
        }
    }

    /// The account at the top, which opens the Account pane, as OrangeFlix's settings have it.
    private var accountRow: some View {
        HStack(spacing: 10) {
            ProfileAvatarView(userProfile: profile, size: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(profile?.displayName ?? String(localized: "preferences.account.signed_out"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("preferences.account.subtitle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .contentShape(.rect)
        .accessibilityAddTraits(section == .account ? .isSelected : [])
        .tag(PreferencesSection.account)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(
                    section == .account
                        ? AnyShapeStyle(Color.accentColor.opacity(0.16))
                        : AnyShapeStyle(Color.primary.opacity(0.04)),
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 2),
        )
    }

    private func sidebarRow(_ item: PreferencesSection) -> some View {
        let chosen = item == section
        return HStack(spacing: 9) {
            SettingsSquircleBadge(symbol: item.icon, color: item.color)
            Text(item.title)
                .font(.system(size: 13, weight: chosen ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .tag(item)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(chosen ? Color.accentColor.opacity(0.16) : Color.clear)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(chosen ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
                }
                .padding(.horizontal, 8),
        )
    }

    /// A search hit, named with the group it belongs to, as OrangeFlix's sidebar does.
    private func resultRow(_ item: PreferencesSection) -> some View {
        Button {
            section = item
            search = ""
        } label: {
            HStack(spacing: 9) {
                SettingsSquircleBadge(symbol: item.icon, color: item.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 12.5))
                    Text(item.group.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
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

    // MARK: - Pages

    @ViewBuilder
    private var page: some View {
        switch section ?? .general {
        case .account:
            AccountSettingsView(profile: profile, auth: auth)
        case .general:
            GeneralSettingsView()
        case .appearance:
            AppearanceSettingsView()
        case .playback:
            PlaybackSettingsView()
        case .shortcuts:
            ShortcutsSettingsView()
        case .about:
            AboutSettingsView()
        }
    }
}

private enum PreferencesGroup: String, CaseIterable, Identifiable {
    case app, playback, system

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .app: "preferences.group.app"
        case .playback: "preferences.group.playback"
        case .system: "preferences.group.system"
        }
    }

    var sections: [PreferencesSection] {
        switch self {
        case .app: [.general, .appearance]
        case .playback: [.playback]
        case .system: [.shortcuts, .about]
        }
    }
}

private enum PreferencesSection: String, CaseIterable, Identifiable {
    case account, general, appearance, playback, shortcuts, about

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .account: "preferences.account"
        case .general: "preferences.general"
        case .appearance: "preferences.appearance"
        case .playback: "preferences.playback"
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
        case .shortcuts: .blue
        case .about: .orange
        }
    }

    var group: PreferencesGroup {
        switch self {
        case .account, .general, .appearance: .app
        case .playback: .playback
        case .shortcuts, .about: .system
        }
    }

    /// Words a search may use for the pane, in German and English, since the sidebar's search
    /// matches them alongside the title.
    var keywords: String {
        switch self {
        case .account: "konto profil account profile abmelden sign out spotify konto"
        case .general: "allgemein sidebar seitenleiste covers titelbilder größe size"
        case .appearance: "darstellung erscheinungsbild hell dunkel automatisch light dark system theme design farben"
        case .playback: "wiedergabe canvas soloist player qualität quality lossless"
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
                    HStack(spacing: 16) {
                        ProfileAvatarView(userProfile: profile, size: 56)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(profile.displayName)
                                .font(.system(size: 17, weight: .semibold))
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
                }
            }

            SettingsSection("preferences.account.session", footer: "preferences.account.session.footer") {
                SettingsRow("preferences.account.status") {
                    Label("preferences.account.active", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                }

                Divider()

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
    @AppStorage("sidebarPlaylistCoverSize") private var sidebarCoverSize = 20.0
    @AppStorage("startpageTopTracksRange") private var topContentRange: TopContentRange = .mid

    var body: some View {
        SettingsPage {
            SettingsSection("preferences.sidebar", footer: "preferences.sidebar.covers.footer") {
                SettingsRow("preferences.sidebar.covers", subtitle: "preferences.sidebar.covers.detail") {
                    Picker("preferences.sidebar.covers", selection: $sidebarCoverSize) {
                        Text("preferences.sidebar.covers.hidden").tag(0.0)
                        Text("preferences.sidebar.covers.small").tag(16.0)
                        Text("preferences.sidebar.covers.medium").tag(20.0)
                        Text("preferences.sidebar.covers.large").tag(24.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }

            SettingsSection("preferences.home") {
                SettingsRow("preferences.home.range", subtitle: "preferences.home.range.detail") {
                    Picker("preferences.home.range", selection: $topContentRange) {
                        Text("home.range.short").tag(TopContentRange.short)
                        Text("home.range.mid").tag(TopContentRange.mid)
                        Text("home.range.long").tag(TopContentRange.long)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        }
    }
}

// MARK: - Appearance

private struct AppearanceSettingsView: View {
    @AppStorage(AppearanceMode.storageKey) private var mode: AppearanceMode = .system

    var body: some View {
        SettingsPage {
            SettingsSection("preferences.appearance", footer: "preferences.appearance.footer") {
                VStack(spacing: 8) {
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
            VStack(alignment: .leading, spacing: 12) {
                if isSetUp {
                    SettingsRow("soloist.status") {
                        Text(statusText)
                            .font(.system(size: 12))
                            .foregroundStyle(isFailed ? Color.red : Color.secondary)
                    }
                    Divider()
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
                }

                if isSetUp, let build = engine.build {
                    Divider()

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
                    }

                    SettingsRow("soloist.validity") {
                        Text("soloist.validity_value \(Self.daysLeft(until: build.expires)) \(build.expires.formatted(date: .abbreviated, time: .omitted))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                if let deviceId = engine.readyDeviceId {
                    Divider()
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
            Picker("soloist.quality", selection: Binding(
                get: { engine.audioQuality },
                set: { quality in
                    guard let quality else { return }
                    Task { await engine.setAudioQuality(quality) }
                },
            )) {
                ForEach(AudioQuality.allCases, id: \.self) { quality in
                    Text(Self.title(quality)).tag(Optional(quality))
                }
            }
            .labelsHidden()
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

    private static func title(_ quality: AudioQuality) -> LocalizedStringKey {
        switch quality {
        case .automatic: "soloist.quality.automatic"
        case .low: "soloist.quality.low"
        case .normal: "soloist.quality.normal"
        case .high: "soloist.quality.high"
        case .veryHigh: "soloist.quality.very_high"
        case .lossless: "soloist.quality.lossless"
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
                        Divider()
                    }
                    SettingsRow(shortcut.title) {
                        Text(verbatim: shortcut.glyphs)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - About

/// The About page, as OrangeFlix's: the app's identity over its icon, the developer and what
/// the app is built on side by side, and the independence notice at the foot.
private struct AboutSettingsView: View {
    var body: some View {
        SettingsPage {
            heroIdentityCard

            developerCard
            componentsCard

            independenceCard
        }
    }

    private var heroIdentityCard: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("app.name")
                        .font(.title.bold())
                        .foregroundStyle(.primary)
                    SettingsPill(verbatim: "v\(DeviceInfo.appVersion)", color: .accentColor)
                }

                Text("about.tagline")
                    .font(.callout)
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
        .padding(20)
        .background {
            shape.fill(
                LinearGradient(
                    colors: [Color.accentColor.opacity(0.14), Color.primary.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing,
                ),
            )
        }
        .overlay {
            shape.strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
        }
    }

    private var developerCard: some View {
        SettingsSection("about.developer") {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 12) {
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

                Divider()

                HStack(spacing: 8) {
                    Text("about.developer.original")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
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
            VStack(spacing: 10) {
                AboutFactRow(label: "about.components.playback", value: "Soloist")
                Divider()
                AboutFactRow(label: "about.components.connect", value: "librespot")
            }
        })
    }

    private var independenceCard: some View {
        SettingsSection("about.independence") {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text("about.independence.body")
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                Divider()

                Text("about.independence.footnote")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A named part of the app and what implements it, as the components card lists them.
private struct AboutFactRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(size: 12).monospaced())
                .foregroundStyle(.primary)
        }
    }
}

/// The developer's GitHub portrait, with the person symbol until, or instead of, it arriving.
private struct DeveloperPortrait: View {
    private static let url = URL(
        string: "https://www.gravatar.com/avatar/f163b408cf74e04d857c250fb31a67a81ba22f4706ba5a7fca4eaee9b4ad8ced?s=192&d=identicon",
    )!

    var body: some View {
        RetryingAsyncImage(url: Self.url, displayPoints: 46) { phase in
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
        .frame(width: 46, height: 46)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
        .accessibilityLabel(Text("about.developer.portrait"))
    }
}
