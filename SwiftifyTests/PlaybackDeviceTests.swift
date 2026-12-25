//
//  PlaybackDeviceTests.swift
//  SwiftifyTests
//
//  How this Mac's session registers on Spotify Connect, and where a play goes.
//

import Foundation
@testable import Swiftify
import Testing

struct NativeDeviceTests {
    /// This Mac now plays natively, so its Connect registration is a visible player rather than
    /// the hidden non-playing device Soloist needed.
    @Test func `this Mac's session registers as a visible player`() async {
        let deviceId = "spotifly_test"
        let controller = SpircController(
            deviceInfo: DeviceInfo(deviceId: deviceId, deviceName: "Swiftify"),
            dealerConnection: DealerConnection(endpoint: "127.0.0.1:1", credentials: spotifyCredentials(), spclientHost: "", deviceId: deviceId),
            volume: 32767,
        )
        let device = await controller.buildDevice().deviceInfo

        #expect(device.canPlay)
        #expect(device.capabilities.canBePlayer)
        #expect(!device.capabilities.hidden)
        #expect(device.volume == 32767)
    }
}

@MainActor
struct PlaybackDeviceTests {
    private let model = PlaybackViewModel.shared

    /// With no native device available, the device that plays takes a play, so a phone still
    /// plays while the session is starting.
    @Test func `without a native device, a play goes to the active device`() {
        #expect(model.playbackDevice(activeDeviceId: "phone", nativeDeviceId: nil) == "phone")
        #expect(model.playbackDevice(activeDeviceId: nil, nativeDeviceId: nil) == nil)
    }

    @Test func `a connected native player takes every play, even while a phone is active`() {
        #expect(model.playbackDevice(activeDeviceId: "phone", nativeDeviceId: "mac") == "mac")
        #expect(model.playbackDevice(activeDeviceId: nil, nativeDeviceId: "mac") == "mac")
    }
}
