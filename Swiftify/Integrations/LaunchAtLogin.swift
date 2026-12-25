//
//  LaunchAtLogin.swift
//  Swiftify
//
//  Whether Swiftify opens when the user logs in, through the system's Login Items.
//

import Foundation
import ServiceManagement

/// Thin helpers over `SMAppService.mainApp`, so the settings row and a future caller share one
/// place that knows how login items are registered. Errors from ServiceManagement are thrown for
/// the caller to show; nothing here traps.
nonisolated enum LaunchAtLogin {
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    /// True while the app is registered, including when macOS is still waiting for the user's
    /// approval in System Settings.
    static var isEnabled: Bool {
        let status = self.status
        return status == .enabled || status == .requiresApproval
    }

    static var requiresApproval: Bool {
        status == .requiresApproval
    }

    static func register() throws {
        try SMAppService.mainApp.register()
    }

    static func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try register()
        } else {
            try unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
