//
//  Updater.swift
//  Swiftify
//
//  Sparkle, and the "Check for Updates…" menu item.
//

import Observation
import Sparkle
import SwiftUI

/// The app's Sparkle updater, which reads the appcast published with this app's GitHub releases.
///
/// One controller for the menu item and the background schedule. Sparkle offers the update,
/// downloads it, verifies its signature and installs it, then relaunches into it; the rest of
/// the app does not have to know an update happened.
@MainActor
@Observable
final class UpdaterModel {
    static let shared = UpdaterModel()

    /// Whether the menu item may run a check. Sparkle says no while one is in progress or an
    /// update is being installed.
    private(set) var canCheckForUpdates = false

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil,
        )

        canCheckObservation = controller.updater.observe(
            \.canCheckForUpdates,
            options: [.initial, .new],
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                canCheckForUpdates = controller.updater.canCheckForUpdates
            }
        }
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    /// Whether Sparkle checks on its own schedule. The Settings toggle writes this, and Sparkle
    /// keeps it in the app's defaults across launches.
    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Whether a found update is downloaded and installed without asking. Off unless chosen,
    /// because installing quits and relaunches the app.
    var automaticallyDownloadsUpdates: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set { controller.updater.automaticallyDownloadsUpdates = newValue }
    }
}

/// The app menu's "Check for Updates…", greyed while Sparkle cannot run one.
///
/// A view of its own because a disabled state read in `SwiftifyCommands.body` would not follow
/// the updater as it changes; this one observes it.
struct CheckForUpdatesView: View {
    let updater: UpdaterModel

    var body: some View {
        Button("menu.check_for_updates") {
            updater.checkForUpdates()
        }
        .disabled(!updater.canCheckForUpdates)
    }
}
