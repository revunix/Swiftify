//
//  AudioQualityTitle.swift
//  Swiftify
//
//  What a streaming quality is called, wherever one is shown
//

import SwiftUI

extension AudioQuality {
    /// The name Settings, the player bar and the quality notices use.
    var title: LocalizedStringKey {
        switch self {
        case .automatic: "soloist.quality.automatic"
        case .low: "soloist.quality.low"
        case .normal: "soloist.quality.normal"
        case .high: "soloist.quality.high"
        case .veryHigh: "soloist.quality.very_high"
        case .lossless: "soloist.quality.lossless"
        }
    }
}
