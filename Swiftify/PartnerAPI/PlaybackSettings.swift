//
//  PlaybackSettings.swift
//  Swiftify
//
//  Spotify's per-device playback settings: the streaming quality a Connect device plays at
//

import Foundation

/// The quality a Connect device streams at, as Spotify's playback-settings service stores it
/// (`spotify.common.media.AudioQuality`). It is a setting of the device on Spotify's side, not
/// of Soloist: Soloist has no option for it and plays whatever the service says, from the next
/// song on. The Spotify app on a phone sets it under Settings → Media quality.
///
/// Measured on 2026-12-02 with Soloist 1.4.0.32: unset, Soloist streamed Ogg Vorbis at
/// 160 kbit/s; set to lossless from the phone, the next track came as FLAC; then set to very
/// high from Swiftify, the service read back 4 and the next track came as 320 kbit/s Vorbis.
/// The phone's own page went on showing lossless, even after the app was restarted: it shows
/// what it wrote, not what the service holds.
///
/// Lossless is `HIFI_24` (6), the one the Spotify app writes; the service's `HIFI` (5) and
/// `PETREL` (7) are left out, and read as no quality.
nonisolated enum AudioQuality: Int, CaseIterable, Sendable {
    case automatic = 0
    case low = 1
    case normal = 2
    case high = 3
    case veryHigh = 4
    case lossless = 6

    /// The native player's tier for this quality. Lossless picks FLAC 24/16 first and falls back
    /// to Ogg only when Spotify refuses it; the lower tiers match rustify's format ranks.
    var streamQuality: StreamQuality {
        switch self {
        case .automatic: .automatic
        case .low: .low
        case .normal: .normal
        case .high: .high
        case .veryHigh: .veryHigh
        case .lossless: .lossless
        }
    }
}

/// The two calls of `spotify.playbacksettings.PlaybackSettingsService` the app makes, on
/// spclient as protobuf over HTTP. The schema is Soloist's own: its binary embeds the
/// descriptors of `playback-settings.proto` and `media.proto`.
/// What Spotify has Soloist play with, on the device settings the service keeps: volume
/// normalization and the six-band equalizer. Both are Spotify's own settings — its mobile app
/// edits the same ones — so Soloist honours them from the next track.
nonisolated struct DeviceSound: Equatable, Sendable {
    var normalize = false
    var equalizerEnabled = false
    /// The bands' gains in dB, in the schema's order: low shelf, low peak, low-mid, high-mid,
    /// high peak, high shelf.
    var equalizerGains: [Float] = Array(repeating: 0, count: 6)
}

nonisolated enum PlaybackSettings {
    /// The `FieldId` numbers of the fields a device keeps, as Soloist's embedded schema names
    /// them (`playback-settings.proto`, read out of its binary on 2026-12-04).
    enum Field {
        static let audioQuality = 1
        static let normalize = 12
        static let equalizerEnabled = 14
        static let equalizerLowShelf = 15
        static let equalizerLowPeak = 16
        static let equalizerLowMidPeak = 17
        static let equalizerHighMidPeak = 18
        static let equalizerHighPeak = 19
        static let equalizerHighShelf = 20

        static let equalizerGains = [15, 16, 17, 18, 19, 20]
    }
    static let path = "playback-settings/spotify.playbacksettings.PlaybackSettingsService/"

    /// `GetDeviceSettingsRequest`: one `Device`, named by its `DeviceDescriptor`.
    static func readRequest(deviceId: String) -> Data {
        ProtobufWriter.message {
            $0.message(field: 1) { device in
                device.message(field: 1) { $0.string(field: 1, deviceId) }
            }
        }
    }

    /// `WriteDeviceValueRequest`: the device, and one `Field` whose id is `AUDIO_QUALITY` (1),
    /// with the enum's number as its `int_value` (3).
    static func writeRequest(_ quality: AudioQuality, deviceId: String) -> Data {
        ProtobufWriter.message {
            $0.message(field: 1) { $0.string(field: 1, deviceId) }
            $0.message(field: 2) { field in
                field.varint(field: 1, 1)
                field.message(field: 2) { $0.varint(field: 3, quality.rawValue) }
            }
        }
    }

    /// `WriteDeviceValueRequest` for a `bool` setting: the device, and the field with `bool_value`
    /// (2) inside `FieldValue`.
    static func writeBoolRequest(field: Int, value: Bool, deviceId: String) -> Data {
        ProtobufWriter.message {
            $0.message(field: 1) { $0.string(field: 1, deviceId) }
            $0.message(field: 2) { field0 in
                field0.varint(field: 1, field)
                field0.message(field: 2) { $0.bool(field: 2, value) }
            }
        }
    }

    /// `WriteDeviceValueRequest` for a `float` setting, which is what a gain is.
    static func writeFloatRequest(field: Int, value: Float, deviceId: String) -> Data {
        ProtobufWriter.message {
            $0.message(field: 1) { $0.string(field: 1, deviceId) }
            $0.message(field: 2) { field0 in
                field0.varint(field: 1, field)
                field0.message(field: 2) { $0.float(field: 4, value) }
            }
        }
    }

    /// The normalization and equalizer in `GetDeviceSettingsResponse`'s `DeviceSettings` (field
    /// 2). Absent fields read as protobuf's defaults, as they do for the quality.
    static func sound(in response: Data) -> DeviceSound? {
        guard let settings = ProtobufReader.firstBytes(field: 2, in: response) else { return nil }
        let fields = ProtobufReader.fields(in: settings)

        var sound = DeviceSound()
        sound.normalize = fields.first { $0.number == Field.normalize && $0.wireType == 0 }?.value == 1
        sound.equalizerEnabled =
            fields.first { $0.number == Field.equalizerEnabled && $0.wireType == 0 }?.value == 1
        for (index, field) in Field.equalizerGains.enumerated() {
            if let gain = fields.first(where: { $0.number == field && $0.wireType == 5 }) {
                sound.equalizerGains[index] = Float(bitPattern: UInt32(truncatingIfNeeded: gain.value))
            }
        }
        return sound
    }

    /// The quality in `GetDeviceSettingsResponse`'s first `DeviceSettings` (field 2), whose
    /// `audio_quality` is field 1. Unset reads as automatic, as protobuf's default does; a
    /// response with no settings at all is nil.
    static func quality(in response: Data) -> AudioQuality? {
        guard let settings = ProtobufReader.firstBytes(field: 2, in: response) else { return nil }
        let number = ProtobufReader.firstVarint(field: 1, in: settings) ?? 0
        return AudioQuality(rawValue: Int(number))
    }
}
