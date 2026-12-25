//
//  IntegrationSettingsView.swift
//  Swiftify
//
//  Settings for the app's system integrations: Discord Rich Presence, launch at login, the
//  proxy new sessions use, and the global hotkeys. A `SettingsPage` of its own, ready to be
//  added as a preferences section later.
//

import AppKit
import SwiftUI

struct IntegrationSettingsView: View {
    @AppStorage(DiscordPresence.appIDKey) private var discordAppID = ""

    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchNeedsApproval = LaunchAtLogin.requiresApproval
    @State private var launchError: String?

    @State private var proxy = ProxySettings()
    @State private var proxyStatus: String?
    @State private var proxyStatusIsError = false

    private var discordConfigured: Bool {
        DiscordIPC.validClientID(discordAppID)
    }

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { setLaunchAtLogin($0) },
        )
    }

    private var proxyStatusText: String? {
        if let proxyStatus {
            return proxyStatus
        }
        return proxy.validationError()?.localizedDescription
    }

    private var proxyShowsError: Bool {
        proxyStatusIsError || proxy.validationError() != nil
    }

    var body: some View {
        SettingsPage {
            discordSection
            launchAtLoginSection
            proxySection
            hotkeysSection
        }
        .onAppear {
            proxy = ProxySession.shared.settings
            refreshLaunchAtLogin()
        }
        .onChange(of: proxy) {
            proxyStatus = nil
            proxyStatusIsError = false
        }
    }

    // MARK: - Discord

    private var discordSection: some View {
        SettingsSection(
            "integration.discord.section",
            footer: "integration.discord.footer",
            accessory: {
                SettingsPill(
                    text: discordConfigured ? "integration.discord.state_on" : "integration.discord.state_off",
                    color: discordConfigured ? .green : Color(nsColor: .secondaryLabelColor),
                )
            },
        ) {
            SettingsRow("integration.discord.app_id") {
                TextField("integration.discord.app_id", text: $discordAppID)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .frame(width: 220)
                    .accessibilityLabel(Text("integration.discord.app_id"))
            }
        }
    }

    // MARK: - Launch at login

    private var launchAtLoginSection: some View {
        SettingsSection(
            "integration.launch_at_login.section",
            footer: "integration.launch_at_login.footer",
        ) {
            SettingsRow(
                "integration.launch_at_login.toggle",
                subtitle: "integration.launch_at_login.subtitle",
            ) {
                Toggle(isOn: launchBinding) {
                    EmptyView()
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(Text("integration.launch_at_login.toggle"))
            }

            if launchNeedsApproval {
                SettingsDivider()
                SettingsRow("integration.launch_at_login.needs_approval") {
                    Button("integration.launch_at_login.approve") {
                        LaunchAtLogin.openSystemSettings()
                    }
                    .controlSize(.small)
                }
            }

            if let launchError {
                SettingsDivider()
                SettingsRow("integration.launch_at_login.failed") {
                    Text(verbatim: launchError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 220, alignment: .trailing)
                }
            }
        }
    }

    // MARK: - Proxy

    private var proxySection: some View {
        SettingsSection(
            "integration.proxy.section",
            footer: "integration.proxy.footer",
            accessory: {
                Button("integration.proxy.apply") {
                    applyProxy()
                }
                .controlSize(.small)
                .disabled(proxy.validationError() != nil)
            },
        ) {
            SettingsMenuRow(
                title: "integration.proxy.mode",
                options: ProxyMode.allCases,
                optionTitle: \.title,
                selection: $proxy.mode,
            )

            if proxy.mode.needsServer {
                SettingsDivider()
                SettingsRow("integration.proxy.host") {
                    TextField("integration.proxy.host", text: $proxy.host)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 220)
                        .accessibilityLabel(Text("integration.proxy.host"))
                }

                SettingsDivider()
                SettingsRow("integration.proxy.port") {
                    TextField("integration.proxy.port", value: $proxy.port, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                        .accessibilityLabel(Text("integration.proxy.port"))
                }

                SettingsDivider()
                SettingsRow("integration.proxy.username") {
                    TextField("integration.proxy.username", text: $proxy.username)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 220)
                        .accessibilityLabel(Text("integration.proxy.username"))
                }

                SettingsDivider()
                SettingsRow("integration.proxy.password") {
                    SecureField("integration.proxy.password", text: $proxy.password)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 220)
                        .accessibilityLabel(Text("integration.proxy.password"))
                }
            }

            if let proxyStatusText {
                SettingsDivider()
                SettingsRow("integration.proxy.status") {
                    Text(verbatim: proxyStatusText)
                        .font(.system(size: 11))
                        .foregroundStyle(proxyShowsError ? .red : .green)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 220, alignment: .trailing)
                }
            }
        }
    }

    // MARK: - Hotkeys

    private var hotkeysSection: some View {
        SettingsSection(
            "integration.hotkeys.section",
            footer: "integration.hotkeys.footer",
        ) {
            ForEach(Array(GlobalHotkey.all.enumerated()), id: \.element.action) { index, hotkey in
                if index > 0 {
                    SettingsDivider()
                }
                SettingsRow(hotkey.title) {
                    SettingsKeycap(glyphs: hotkey.glyphs)
                }
            }
        }
    }

    // MARK: - Actions

    private func setLaunchAtLogin(_ enabled: Bool) {
        launchError = nil
        do {
            try LaunchAtLogin.setEnabled(enabled)
        } catch {
            launchError = error.localizedDescription
        }
        refreshLaunchAtLogin()
    }

    private func refreshLaunchAtLogin() {
        launchAtLogin = LaunchAtLogin.isEnabled
        launchNeedsApproval = LaunchAtLogin.requiresApproval
    }

    private func applyProxy() {
        do {
            try ProxySession.shared.apply(proxy)
            proxy = ProxySession.shared.settings
            proxyStatus = String(localized: "integration.proxy.saved")
            proxyStatusIsError = false
        } catch {
            proxyStatus = error.localizedDescription
            proxyStatusIsError = true
        }
    }
}
