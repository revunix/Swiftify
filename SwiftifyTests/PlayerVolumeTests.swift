//
//  PlayerVolumeTests.swift
//  SwiftifyTests
//
//  The volume the bar last set, handed back to Soloist at launch: it keeps none of its own.
//

import Foundation
@testable import Swiftify
import Testing

struct PlayerVolumeTests {
    @Test func `the engine starts at the level the bar last set`() {
        #expect(SoloistEngine.initialVolumeArgument(100) == ["-i", "100"])
        #expect(SoloistEngine.initialVolumeArgument(0) == ["-i", "0"])
    }

    /// A fresh install has set nothing, and Soloist's own default stands.
    @Test func `nothing to restore passes no flag`() {
        #expect(SoloistEngine.initialVolumeArgument(nil) == [])
    }

    /// The flag is 0–100; a percentage outside it would be read as something else.
    @Test func `a percentage outside the flag's range is clamped`() {
        #expect(SoloistEngine.initialVolumeArgument(140) == ["-i", "100"])
        #expect(SoloistEngine.initialVolumeArgument(-3) == ["-i", "0"])
    }
}
