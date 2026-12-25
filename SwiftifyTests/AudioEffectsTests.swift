//
//  AudioEffectsTests.swift
//  SwiftifyTests
//
//  The persisted local audio effects: their defaults, JSON round trip, clamping, presets,
//  preamp approximation and effect mappings, without needing an audio engine to run.
//

import AVFoundation
import Foundation
@testable import Swiftify
import Testing

struct AudioEffectsTests {
    @Test func `defaults are neutral with twelve bands`() {
        let settings = AudioEffectsSettings.defaults

        #expect(settings.equalizerEnabled)
        #expect(settings.bandGains == Array(repeating: Float(0), count: AudioEffectsSettings.bandCount))
        #expect(settings.preset == .flat)
        #expect(settings.effect == .none)
        #expect(settings.autoPreamp)
        #expect(!settings.limiterEnabled)
        #expect(AudioEffectsSettings.bandCount == 12)
        #expect(AudioEffectsSettings.bandFrequencies == [
            32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 12_000, 16_000, 20_000,
        ])
        #expect(AudioEffectsSettings.storageKey == "audioEffectsSettings")
    }

    @Test func `settings survive a JSON round trip`() throws {
        var original = AudioEffectsSettings(
            equalizerEnabled: true,
            preset: .rock,
            effect: .telephone,
            autoPreamp: false,
            limiterEnabled: false,
        )
        original.applyPreset(.rock)

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AudioEffectsSettings.self, from: data)

        #expect(decoded == original)
        #expect(decoded.bandGains == AudioEQPreset.rock.bandGains)
        #expect(decoded.effect == .telephone)
        #expect(decoded.limiterEnabled == false)
    }

    @Test func `version one storage leaves the old factory limiter off`() throws {
        let old = #"{"effect":"none","preset":"flat","limiterEnabled":true,"autoPreamp":true,"bandGains":[0,0,0,0,0,0,0,0,0,0,0,0],"equalizerEnabled":false}"#
        let decoded = try JSONDecoder().decode(AudioEffectsSettings.self, from: Data(old.utf8))
        #expect(!decoded.limiterEnabled)

        let suite = "SwiftifyTests.AudioEffectsMigration"
        let store = try #require(UserDefaults(suiteName: suite))
        store.removePersistentDomain(forName: suite)
        defer { store.removePersistentDomain(forName: suite) }

        var explicit = AudioEffectsSettings(limiterEnabled: true)
        explicit.save(to: store)
        #expect(AudioEffectsSettings.load(from: store).limiterEnabled)
        let data = try JSONEncoder().encode(explicit)
        #expect(try JSONDecoder().decode(AudioEffectsSettings.self, from: data).limiterEnabled)
    }

    @Test func `decode fills missing fields and rejects unknown presets and effects`() throws {
        let json = #"{"equalizerEnabled":false,"preset":"noSuch","effect":"noSuch"}"#
        let data = try #require(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode(AudioEffectsSettings.self, from: data)

        #expect(!decoded.equalizerEnabled)
        #expect(decoded.bandGains == Array(repeating: Float(0), count: 12))
        #expect(decoded.preset == .flat)
        #expect(decoded.effect == .none)
        #expect(decoded.autoPreamp)
        #expect(!decoded.limiterEnabled)
    }

    @Test func `an empty object decodes to defaults`() throws {
        let data = try #require("{}".data(using: .utf8))
        let decoded = try JSONDecoder().decode(AudioEffectsSettings.self, from: data)

        #expect(decoded == AudioEffectsSettings.defaults)
    }

    @Test func `decoding clamps gains and fixes the band count`() throws {
        let json = #"{"bandGains":[99,-99,2.5,-40,4.0,5,6,7,8,9,10,11.5,13,14]}"#
        let data = try #require(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode(AudioEffectsSettings.self, from: data)

        #expect(decoded.bandGains.count == 12)
        #expect(decoded.bandGains == [12, -12, 2.5, -12, 4, 5, 6, 7, 8, 9, 10, 11.5])
    }

    @Test func `init clamps non finite and out of range gains`() {
        let settings = AudioEffectsSettings(bandGains: [
            .nan, .infinity, -.infinity, 30, -30, 0.25, 1, 2, 3, 4, 5, 6, 7,
        ])

        #expect(settings.bandGains == [0, 0, 0, 12, -12, 0.25, 1, 2, 3, 4, 5, 6])
        #expect(AudioEffectsSettings.clampedGain(.nan) == 0)
        #expect(AudioEffectsSettings.clampedGain(.infinity) == 0)
        #expect(AudioEffectsSettings.clampedGain(-.infinity) == 0)
        #expect(AudioEffectsSettings.clampedGain(99) == 12)
        #expect(AudioEffectsSettings.clampedGain(-99) == -12)

        let short = AudioEffectsSettings(bandGains: [1, 2])
        #expect(short.bandGains == [1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test func `presets set all twelve gains and stay in range`() {
        #expect(AudioEQPreset.allCases.map(\.rawValue) == [
            "flat", "bassBoost", "trebleBoost", "vocal", "classical", "electronic", "rock", "pop",
        ])

        for preset in AudioEQPreset.allCases {
            #expect(preset.bandGains.count == AudioEffectsSettings.bandCount)
            #expect(preset.bandGains.allSatisfy { AudioEffectsSettings.gainRange.contains($0) })

            var settings = AudioEffectsSettings(bandGains: Array(repeating: 3, count: 12))
            settings.applyPreset(preset)

            #expect(settings.preset == preset)
            #expect(settings.bandGains == preset.bandGains)
        }

        #expect(AudioEQPreset.flat.bandGains.allSatisfy { $0 == 0 })
        #expect(AudioEQPreset.bassBoost.bandGains[0] > 0)
        #expect(AudioEQPreset.bassBoost.bandGains[0] > AudioEQPreset.bassBoost.bandGains[11])
        #expect(AudioEQPreset.trebleBoost.bandGains[11] > 0)
        #expect(AudioEQPreset.trebleBoost.bandGains[11] > AudioEQPreset.trebleBoost.bandGains[0])
    }

    @Test func `auto preamp leaves headroom for the highest boost`() {
        var settings = AudioEffectsSettings(
            bandGains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 6, 2],
            autoPreamp: true,
        )
        #expect(settings.preampGainDb == -6)

        settings.autoPreamp = false
        #expect(settings.preampGainDb == 0)

        settings.autoPreamp = true
        settings.equalizerEnabled = false
        #expect(settings.preampGainDb == 0)

        let cutsOnly = AudioEffectsSettings(bandGains: [0, 0, 0, 0, 0, 0, 0, 0, 0, -2, -4, -1])
        #expect(cutsOnly.preampGainDb == 0)
    }

    @Test func `effects map to distinct chain parameters`() {
        #expect(AudioEffect.allCases.map(\.rawValue) == [
            "none", "underwater", "underwaterWave", "loFi", "telephone", "echo", "chorus", "reverb",
        ])

        let none = AudioEffect.none.configuration
        #expect(!none.isActive)
        #expect(none.distortionWetDryMix == 0)
        #expect(none.delayWetDryMix == 0)
        #expect(none.reverbWetDryMix == 0)

        let telephone = AudioEffect.telephone.configuration
        #expect(telephone.isActive)
        #expect(telephone.distortionPresetRawValue == AVAudioUnitDistortionPreset.speechRadioTower.rawValue)
        #expect(telephone.distortionWetDryMix > 0)
        #expect(telephone.delayWetDryMix > 0)
        #expect(telephone.reverbWetDryMix > 0)

        let echo = AudioEffect.echo.configuration
        #expect(echo.isActive)
        #expect(echo.distortionWetDryMix == 0)
        #expect(echo.delayWetDryMix > 0)
        #expect(echo.reverbWetDryMix == 0)

        let chorus = AudioEffect.chorus.configuration
        #expect(chorus.isActive)
        #expect(chorus.distortionWetDryMix == 0)
        #expect(chorus.reverbPresetRawValue == AVAudioUnitReverbPreset.plate.rawValue)
        #expect(chorus.delayTime < echo.delayTime)

        let reverb = AudioEffect.reverb.configuration
        #expect(reverb.isActive)
        #expect(reverb.distortionWetDryMix == 0)
        #expect(reverb.delayWetDryMix == 0)
        #expect(reverb.reverbWetDryMix > 0)
        #expect(reverb.reverbPresetRawValue == AVAudioUnitReverbPreset.largeHall.rawValue)

        let configurations = AudioEffect.allCases.map(\.configuration)
        #expect(Set(configurations.map(\.distortionPresetRawValue)).count >= 3)
    }

    @Test func `settings load and save under the audioEffectsSettings key`() throws {
        let suite = "SwiftifyTests.AudioEffects"
        let store = try #require(UserDefaults(suiteName: suite))
        store.removePersistentDomain(forName: suite)
        defer { store.removePersistentDomain(forName: suite) }

        var settings = AudioEffectsSettings()
        settings.applyPreset(.vocal)
        settings.effect = .echo
        settings.autoPreamp = false
        settings.limiterEnabled = false
        settings.save(to: store)

        #expect(store.data(forKey: "audioEffectsSettings") != nil)
        #expect(AudioEffectsSettings.load(from: store) == settings)

        store.set(Data("not json".utf8), forKey: "audioEffectsSettings")
        #expect(AudioEffectsSettings.load(from: store) == .defaults)

        store.removeObject(forKey: "audioEffectsSettings")
        #expect(AudioEffectsSettings.load(from: store) == .defaults)
    }
}
