//
//  PlayerVolume.swift
//  Swiftify
//
//  The volume this Mac last set, kept where a launch can find it.
//

import Foundation

/// The last volume the player bar set, as a percentage.
///
/// **Soloist keeps none of its own.** Its `--initial-volume` defaults to 40 and its data
/// directory's `settings/prefs` holds the cache size and the clock but no volume, so a relaunch
/// came up at 40 however the slider had been left. The player writes every level it sets here,
/// and `SoloistEngine` hands the last one back to the engine at launch.
enum PlayerVolume {
    private static let key = "playerVolumePercent"

    /// Nil until a level has been set, so a fresh install keeps Soloist's own default.
    static var lastPercent: Int? {
        get { UserDefaults.standard.object(forKey: key) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
