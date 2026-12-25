//
//  AudioEffects.swift
//  Swiftify
//
//  Local audio DSP for the native player: the persisted equalizer and effect settings, their
//  presets and effect mappings, and the AVAudioEngine effect chain a track plays through.
//

import AVFoundation
import AudioToolbox
import Foundation

// MARK: - Presets

/// The equalizer presets offered in Settings. Each one sets all twelve band gains at once.
nonisolated enum AudioEQPreset: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case flat
    case bassBoost
    case trebleBoost
    case vocal
    case classical
    case electronic
    case rock
    case pop

    var id: String { rawValue }

    /// Gain in dB for each band, in `AudioEffectsSettings.bandFrequencies` order.
    var bandGains: [Float] {
        switch self {
        case .flat:
            [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost:
            [7, 6, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]
        case .trebleBoost:
            [0, 0, 0, 0, 0, 0, 0, 1, 3, 5, 6, 7]
        case .vocal:
            [-2, -1, 0, 2, 4, 5, 4, 2, 0, -1, -2, -2]
        case .classical:
            [4, 3, 2, 0, -1, -1, 0, 1, 2, 3, 4, 4]
        case .electronic:
            [5, 4, 2, 0, -2, -1, 1, 3, 4, 5, 5, 6]
        case .rock:
            [5, 4, 2, 0, -2, -1, 0, 2, 4, 5, 6, 6]
        case .pop:
            [2, 2, 1, 0, 1, 3, 4, 4, 2, 1, 0, 0]
        }
    }
}

// MARK: - Effects

/// One optional colour effect after the equalizer. The chain only plays one at a time.
nonisolated enum AudioEffect: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case none
    case underwater
    case underwaterWave
    case loFi
    case telephone
    case echo
    case chorus
    case reverb

    var id: String { rawValue }

    var configuration: AudioEffectConfiguration {
        switch self {
        case .none:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.drumsBitBrush.rawValue,
                distortionWetDryMix: 0,
                delayTime: 0,
                delayFeedback: 0,
                delayLowPassCutoff: 15_000,
                delayWetDryMix: 0,
                reverbPresetRawValue: AVAudioUnitReverbPreset.smallRoom.rawValue,
                reverbWetDryMix: 0,
            )
        case .underwater:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.speechWaves.rawValue,
                distortionWetDryMix: 35,
                delayTime: 0.004,
                delayFeedback: 10,
                delayLowPassCutoff: 450,
                delayWetDryMix: 65,
                reverbPresetRawValue: AVAudioUnitReverbPreset.smallRoom.rawValue,
                reverbWetDryMix: 20,
            )
        case .underwaterWave:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.speechWaves.rawValue,
                distortionWetDryMix: 55,
                delayTime: 0.008,
                delayFeedback: 35,
                delayLowPassCutoff: 650,
                delayWetDryMix: 80,
                reverbPresetRawValue: AVAudioUnitReverbPreset.smallRoom.rawValue,
                reverbWetDryMix: 35,
            )
        case .loFi:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.drumsLoFi.rawValue,
                distortionWetDryMix: 55,
                delayTime: 0.04,
                delayFeedback: 20,
                delayLowPassCutoff: 3200,
                delayWetDryMix: 30,
                reverbPresetRawValue: AVAudioUnitReverbPreset.smallRoom.rawValue,
                reverbWetDryMix: 8,
            )
        case .telephone:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.speechRadioTower.rawValue,
                distortionWetDryMix: 75,
                delayTime: 0.025,
                delayFeedback: 8,
                delayLowPassCutoff: 3000,
                delayWetDryMix: 25,
                reverbPresetRawValue: AVAudioUnitReverbPreset.smallRoom.rawValue,
                reverbWetDryMix: 6,
            )
        case .echo:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.drumsBitBrush.rawValue,
                distortionWetDryMix: 0,
                delayTime: 0.3,
                delayFeedback: 45,
                delayLowPassCutoff: 8000,
                delayWetDryMix: 45,
                reverbPresetRawValue: AVAudioUnitReverbPreset.smallRoom.rawValue,
                reverbWetDryMix: 0,
            )
        case .chorus:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.drumsBitBrush.rawValue,
                distortionWetDryMix: 0,
                delayTime: 0.015,
                delayFeedback: 25,
                delayLowPassCutoff: 12_000,
                delayWetDryMix: 55,
                reverbPresetRawValue: AVAudioUnitReverbPreset.plate.rawValue,
                reverbWetDryMix: 12,
            )
        case .reverb:
            AudioEffectConfiguration(
                distortionPresetRawValue: AVAudioUnitDistortionPreset.drumsBitBrush.rawValue,
                distortionWetDryMix: 0,
                delayTime: 0,
                delayFeedback: 0,
                delayLowPassCutoff: 15_000,
                delayWetDryMix: 0,
                reverbPresetRawValue: AVAudioUnitReverbPreset.largeHall.rawValue,
                reverbWetDryMix: 45,
            )
        }
    }
}

/// The concrete parameters an `AudioEffect` sets on the distortion, delay and reverb units.
/// Kept as plain values so the mapping is deterministic and testable without an engine.
nonisolated struct AudioEffectConfiguration: Equatable, Sendable {
    var distortionPresetRawValue: Int
    var distortionWetDryMix: Float
    var delayTime: TimeInterval
    var delayFeedback: Float
    var delayLowPassCutoff: Float
    var delayWetDryMix: Float
    var reverbPresetRawValue: Int
    var reverbWetDryMix: Float

    var isActive: Bool {
        distortionWetDryMix > 0 || delayWetDryMix > 0 || reverbWetDryMix > 0
    }
}

// MARK: - Settings

/// The native player's local audio effects, persisted as JSON in UserDefaults under
/// `audioEffectsSettings`. Values are sanitized on every load, decode and init so the DSP chain
/// never sees out-of-range gains or a short band array.
nonisolated struct AudioEffectsSettings: Codable, Equatable, Sendable {
    static let storageKey = "audioEffectsSettings"
    static let bandCount = 12
    static let bandFrequencies: [Float] = [
        32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 12_000, 16_000, 20_000,
    ]
    static let gainRange: ClosedRange<Float> = -12 ... 12
    /// Version 2 disables the limiter by default and leaves an old factory limiter off.
    static let currentVersion = 2
    static let defaults = AudioEffectsSettings()

    var equalizerEnabled: Bool
    var bandGains: [Float]
    var preset: AudioEQPreset
    var effect: AudioEffect
    var autoPreamp: Bool
    var limiterEnabled: Bool

    init(
        equalizerEnabled: Bool = true,
        bandGains: [Float] = Array(repeating: 0, count: AudioEffectsSettings.bandCount),
        preset: AudioEQPreset = .flat,
        effect: AudioEffect = .none,
        autoPreamp: Bool = true,
        limiterEnabled: Bool = false,
    ) {
        self.equalizerEnabled = equalizerEnabled
        self.bandGains = Self.normalized(bandGains)
        self.preset = preset
        self.effect = effect
        self.autoPreamp = autoPreamp
        self.limiterEnabled = limiterEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case equalizerEnabled
        case bandGains
        case preset
        case effect
        case autoPreamp
        case limiterEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        equalizerEnabled = try container.decodeIfPresent(Bool.self, forKey: .equalizerEnabled) ?? true
        bandGains = Self.normalized(try container.decodeIfPresent([Float].self, forKey: .bandGains) ?? [])

        if let rawPreset = try? container.decodeIfPresent(String.self, forKey: .preset),
           let decodedPreset = AudioEQPreset(rawValue: rawPreset)
        {
            preset = decodedPreset
        } else {
            preset = .flat
        }

        if let rawEffect = try? container.decodeIfPresent(String.self, forKey: .effect),
           let decodedEffect = AudioEffect(rawValue: rawEffect)
        {
            effect = decodedEffect
        } else {
            effect = .none
        }

        autoPreamp = try container.decodeIfPresent(Bool.self, forKey: .autoPreamp) ?? true
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        let storedLimiter = try container.decodeIfPresent(Bool.self, forKey: .limiterEnabled) ?? false
        // Version 1 wrote limiterEnabled = true as the factory setting even when every other
        // stage was off. Leave that old default bypassed until the user enables it deliberately.
        limiterEnabled = version >= Self.currentVersion ? storedLimiter : false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentVersion, forKey: .version)
        try container.encode(equalizerEnabled, forKey: .equalizerEnabled)
        try container.encode(bandGains, forKey: .bandGains)
        try container.encode(preset, forKey: .preset)
        try container.encode(effect, forKey: .effect)
        try container.encode(autoPreamp, forKey: .autoPreamp)
        try container.encode(limiterEnabled, forKey: .limiterEnabled)
    }

    /// The settings with a full twelve-element array of clamped gains.
    func sanitized() -> AudioEffectsSettings {
        var copy = self
        copy.bandGains = Self.normalized(bandGains)
        return copy
    }

    static func normalized(_ gains: [Float]) -> [Float] {
        (0 ..< bandCount).map { index in
            clampedGain(index < gains.count ? gains[index] : 0)
        }
    }

    static func clampedGain(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(max(value, gainRange.lowerBound), gainRange.upperBound)
    }

    /// Auto preamp approximation: lower the preamp by the largest boost, leaving that much
    /// headroom for the EQ before the limiter. Zero when the equalizer or auto preamp is off.
    var preampGainDb: Float {
        guard equalizerEnabled, autoPreamp else { return 0 }
        let highestBoost = max(0, bandGains.max() ?? 0)
        return -min(highestBoost, -Self.gainRange.lowerBound)
    }

    mutating func applyPreset(_ preset: AudioEQPreset) {
        self.preset = preset
        bandGains = Self.normalized(preset.bandGains)
    }

    static func load(from store: UserDefaults = .standard) -> AudioEffectsSettings {
        guard let data = store.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(AudioEffectsSettings.self, from: data)
        else {
            return .defaults
        }
        return decoded.sanitized()
    }

    func save(to store: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(sanitized()) else { return }
        store.set(data, forKey: Self.storageKey)
    }
}

// MARK: - Effect chain

/// The AVAudioEngine effect chain: player -> EQ -> distortion -> delay -> reverb -> limiter ->
/// mainMixer. Every unit stays connected; an unused unit is bypassed so toggling settings
/// settles immediately without rebuilding the graph. Music plays through this chain; narration
/// keeps its own dry player connection.
nonisolated final class AudioEffectChain {
    let engine: AVAudioEngine
    let player: AVAudioPlayerNode
    let equalizer: AVAudioUnitEQ
    let distortion: AVAudioUnitDistortion
    let delay: AVAudioUnitDelay
    let reverb: AVAudioUnitReverb
    let limiter: AVAudioUnitEffect

    private var analyzer: AudioSpectrumAnalyzer?
    private var hasSpectrumTap = false

    init(engine: AVAudioEngine, player: AVAudioPlayerNode, format: AVAudioFormat) {
        self.engine = engine
        self.player = player
        equalizer = AVAudioUnitEQ(numberOfBands: AudioEffectsSettings.bandCount)
        distortion = AVAudioUnitDistortion()
        delay = AVAudioUnitDelay()
        reverb = AVAudioUnitReverb()

        let limiterDescription = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0,
        )
        limiter = AVAudioUnitEffect(audioComponentDescription: limiterDescription)

        engine.attach(player)
        engine.attach(equalizer)
        engine.attach(distortion)
        engine.attach(delay)
        engine.attach(reverb)
        engine.attach(limiter)

        engine.connect(player, to: equalizer, format: format)
        engine.connect(equalizer, to: distortion, format: format)
        engine.connect(distortion, to: delay, format: format)
        engine.connect(delay, to: reverb, format: format)
        engine.connect(reverb, to: limiter, format: format)
        engine.connect(limiter, to: engine.mainMixerNode, format: format)
    }

    /// Applies every setting to the live units, bypassing whatever is off. When nothing else is
    /// processing, even an enabled limiter stays out of the path: a bare chain must be clean.
    func apply(_ settings: AudioEffectsSettings) {
        let settings = settings.sanitized()
        let processing = settings.equalizerEnabled || settings.effect != .none

        equalizer.bypass = !settings.equalizerEnabled
        equalizer.globalGain = settings.preampGainDb
        for (index, band) in equalizer.bands.enumerated() where index < AudioEffectsSettings.bandCount {
            band.filterType = .parametric
            band.frequency = AudioEffectsSettings.bandFrequencies[index]
            band.bandwidth = 1.0
            band.gain = settings.equalizerEnabled ? settings.bandGains[index] : 0
            band.bypass = false
        }

        let configuration = settings.effect.configuration

        distortion.bypass = configuration.distortionWetDryMix <= 0
        if configuration.distortionWetDryMix > 0 {
            if let preset = AVAudioUnitDistortionPreset(rawValue: configuration.distortionPresetRawValue) {
                distortion.loadFactoryPreset(preset)
            }
            distortion.preGain = 0
            distortion.wetDryMix = configuration.distortionWetDryMix
        }

        delay.bypass = configuration.delayWetDryMix <= 0
        if configuration.delayWetDryMix > 0 {
            delay.delayTime = configuration.delayTime
            delay.feedback = configuration.delayFeedback
            delay.lowPassCutoff = configuration.delayLowPassCutoff
            delay.wetDryMix = configuration.delayWetDryMix
        }

        reverb.bypass = configuration.reverbWetDryMix <= 0
        if configuration.reverbWetDryMix > 0 {
            if let preset = AVAudioUnitReverbPreset(rawValue: configuration.reverbPresetRawValue) {
                reverb.loadFactoryPreset(preset)
            }
            reverb.wetDryMix = configuration.reverbWetDryMix
        }

        limiter.bypass = !(settings.limiterEnabled && processing)
        debugLog(
            "AudioEffects",
            "Applied eq=\(settings.equalizerEnabled) effect=\(settings.effect.rawValue) limiter=\(settings.limiterEnabled && processing) autoPreamp=\(settings.autoPreamp) gains=\(settings.bandGains)",
        )
    }

    /// Installs the spectrum tap on the main mixer. The tap keeps only its analyzer, never this
    /// chain, its engine or the pipeline; removing the tap releases the analyzer.
    func installSpectrumTap() {
        guard !hasSpectrumTap else { return }
        let analyzer = AudioSpectrumAnalyzer()
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            let levels = analyzer.analyze(buffer)
            Task { @MainActor in
                AudioSpectrumModel.shared.update(levels)
            }
        }
        self.analyzer = analyzer
        hasSpectrumTap = true
    }

    func removeSpectrumTap() {
        guard hasSpectrumTap else { return }
        engine.mainMixerNode.removeTap(onBus: 0)
        hasSpectrumTap = false
        analyzer = nil
    }
}
