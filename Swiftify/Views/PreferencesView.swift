//
//  PreferencesView.swift
//  Swiftify
//
//  The settings window: General, Playback and Shortcuts, with the version at its foot
//

import SwiftUI

/// The redesign's settings window (`plans/done/redesign-settings.md`): only what the app acts on.
/// The handoff's offline cache, Dock and notification switches, volume levelling and Autoplay
/// have nothing behind them here, so they are not offered.
struct PreferencesView: View {
    var sessions: LoggedInSessions?

    @State private var section: PreferencesSection? = .general
    @State private var search = ""

    private var profile: UserProfile? {
        sessions?.current?.store.userProfile
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                accountCard

                if search.isEmpty {
                    ForEach(PreferencesGroup.allCases) { group in
                        Section(group.title) {
                            ForEach(group.sections) { item in
                                sidebarRow(item)
                            }
                        }
                    }
                } else {
                    let matches = PreferencesSection.allCases.filter {
                        String(localized: $0.title).localizedStandardContains(search)
                    }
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
            .toolbar(removing: .sidebarToggle)
            .searchable(text: $search, placement: .sidebar, prompt: Text("preferences.search"))
            .onSubmit(of: .search) {
                if let first = PreferencesSection.allCases.first(where: {
                    String(localized: $0.title).localizedStandardContains(search)
                }) {
                    section = first
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 236, max: 268)
        } detail: {
            Group {
                switch section ?? .general {
                case .general:
                    GeneralSettingsView()
                case .playback:
                    PlaybackSettingsView()
                case .shortcuts:
                    ShortcutsSettingsView()
                case .about:
                    AboutSettingsView()
                }
            }
            .navigationTitle(Text((section ?? .general).title))
        }
        .toolbar(removing: .sidebarToggle)
        .frame(minWidth: 920, idealWidth: 1000, minHeight: 540, idealHeight: 720)
    }

    /// The account at the top, as OrangeFlix's settings have it.
    private var accountCard: some View {
        HStack(spacing: 10) {
            ProfileAvatarView(userProfile: profile, size: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(profile?.displayName ?? String(localized: "preferences.account.signed_out"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("preferences.account.subtitle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
        )
    }

    private func sidebarRow(_ item: PreferencesSection) -> some View {
        let chosen = item == section
        return HStack(spacing: 9) {
            SettingsBadge(symbol: item.icon, color: item.color)
            Text(item.title)
                .font(.system(size: 13, weight: chosen ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .tag(item)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(chosen ? Color.primary.opacity(0.08) : Color.clear)
                .padding(.horizontal, 8)
        )
    }

    /// A search hit, named with the section it opens, as OrangeFlix's sidebar does.
    private func resultRow(_ item: PreferencesSection) -> some View {
        Button {
            section = item
            search = ""
        } label: {
            HStack(spacing: 9) {
                SettingsBadge(symbol: item.icon, color: item.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 12.5))
                    Text(item.group.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private enum PreferencesGroup: String, CaseIterable, Identifiable {
    case app, system

    var id: String {
        rawValue
    }

    var title: LocalizedStringKey {
        switch self {
        case .app: "preferences.group.app"
        case .system: "preferences.group.system"
        }
    }

    var sections: [PreferencesSection] {
        switch self {
        case .app: [.general, .playback]
        case .system: [.shortcuts, .about]
        }
    }
}

private enum PreferencesSection: String, CaseIterable, Identifiable {
    case general, playback, shortcuts, about

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .general: "preferences.general"
        case .playback: "preferences.playback"
        case .shortcuts: "preferences.shortcuts"
        case .about: "preferences.about"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape.fill"
        case .playback: "speaker.wave.3.fill"
        case .shortcuts: "command"
        case .about: "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: .gray
        case .playback: .purple
        case .shortcuts: .blue
        case .about: .orange
        }
    }

    var group: PreferencesGroup {
        switch self {
        case .general, .playback: .app
        case .shortcuts, .about: .system
        }
    }
}

/// The redesigned sidebar's badge: a rounded square in the area's colour with its symbol in
/// white, as OrangeFlix's settings have.
private struct SettingsBadge: View {
    let symbol: String
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [color, color.opacity(0.65)],
                    startPoint: .top,
                    endPoint: .bottom,
                ),
            )
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 22, height: 22)
    }
}

private struct AboutSettingsView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note.house.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("app.name")
                .font(.title.bold())
            Text(verbatim: DeviceInfo.appVersion)
                .foregroundStyle(.secondary)
            Link(destination: URL(string: "https://github.com/ralph/Swiftify")!) {
                Text(verbatim: "github.com/ralph/Swiftify")
            }
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @AppStorage(AppearanceMode.storageKey) private var appearanceMode: AppearanceMode = .system
    @AppStorage("sidebarPlaylistCoverSize") private var sidebarCoverSize = 20.0

    var body: some View {
        Form {
            Section("preferences.sidebar") {
                Picker("preferences.sidebar.covers", selection: $sidebarCoverSize) {
                    Text("preferences.sidebar.covers.hidden").tag(0.0)
                    Text("preferences.sidebar.covers.small").tag(16.0)
                    Text("preferences.sidebar.covers.medium").tag(20.0)
                    Text("preferences.sidebar.covers.large").tag(24.0)
                }
                .pickerStyle(.segmented)
            }

            Picker("preferences.appearance", selection: Binding(
                get: { appearanceMode },
                set: { newValue in
                    appearanceMode = newValue
                    newValue.apply()
                },
            )) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.titleKey).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

// MARK: - Playback

/// What plays on this Mac: Spotify's Soloist, the only player, and its key.
private struct PlaybackSettingsView: View {
    @AppStorage("showTrackCanvas") private var showTrackCanvas = true

    var body: some View {
        Form {
            Section {
                Toggle("preferences.playback.canvas", isOn: $showTrackCanvas)
            }

            SoloistSection()
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Spotify's Soloist as this Mac's player: the key, the download, and where it stands
/// (`SoloistEngine`), with the build it runs and how long that has left. Once set up, the key
/// shows as saved, never as itself, and Change opens the field again: a new key restarts
/// Soloist with it.
private struct SoloistSection: View {
    @AppStorage(SoloistEngine.setUpKey) private var isSetUp = false
    @State private var key = ""
    @State private var isChangingKey = false
    private let engine = SoloistEngine.shared

    var body: some View {
        Section {
            if isSetUp {
                LabeledContent("soloist.status") {
                    Text(statusText)
                        .foregroundStyle(isFailed ? .red : .secondary)
                }
            }
            if !editsKey {
                LabeledContent("soloist.key") {
                    HStack {
                        Text("soloist.key_saved")
                            .foregroundStyle(.secondary)
                        Button("soloist.edit_key") { isChangingKey = true }
                    }
                }
            } else {
                SecureField("soloist.key", text: $key)
                HStack {
                    Link("soloist.get_key", destination: URL(string: "https://developer.spotify.com/dashboard/soloist")!)
                    Spacer()
                    if isChangingKey {
                        Button("action.cancel") {
                            key = ""
                            isChangingKey = false
                        }
                    }
                    Button(isSetUp ? "soloist.change_key" : "soloist.use") {
                        let entered = key
                        key = ""
                        isChangingKey = false
                        Task { await engine.choose(key: entered) }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if isSetUp, let build = engine.build {
                LabeledContent("soloist.version") {
                    HStack {
                        if engine.isReinstalling {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(verbatim: build.version)
                            .foregroundStyle(.secondary)
                        Button("soloist.reinstall") {
                            Task { await engine.reinstall() }
                        }
                        .disabled(engine.isReinstalling || engine.status == .installing || engine.status == .starting)
                    }
                }
                if let reinstallError = engine.reinstallError {
                    Text(verbatim: reinstallError)
                        .foregroundStyle(.red)
                }
                LabeledContent("soloist.validity") {
                    Text("soloist.validity_value \(Self.daysLeft(until: build.expires)) \(build.expires.formatted(date: .abbreviated, time: .omitted))")
                        .foregroundStyle(.secondary)
                }
            }
            if let deviceId = engine.readyDeviceId {
                QualityPicker()
                    .task(id: deviceId) { await engine.loadAudioQuality() }
            }
        } header: {
            Text(verbatim: "Spotify Soloist")
        } footer: {
            Text("soloist.footer")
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
        .disabled(engine.audioQuality == nil)
        Text(verbatim: engine.audioQualityError ?? String(localized: "soloist.quality.next_song"))
            .font(.caption)
            .foregroundStyle(engine.audioQualityError == nil ? .secondary : Color.red)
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
        Form {
            ForEach(AppShortcut.allCases, id: \.self) { shortcut in
                LabeledContent(shortcut.title) {
                    Text(verbatim: shortcut.glyphs)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
