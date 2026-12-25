//
//  PlayerVolume.swift
//  Swiftify
//
//  The volume this Mac last set, kept where a launch can find it.
//

import Foundation

/// The last volume the player bar set, as a percentage.
///
/// The native player reads it at launch to register this Mac at the level it was left at.
enum PlayerVolume {
    nonisolated static let key = "playerVolumePercent"

    /// Nil until a level has been set, so a fresh install keeps the default volume.
    nonisolated static var lastPercent: Int? {
        get { UserDefaults.standard.object(forKey: key) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
