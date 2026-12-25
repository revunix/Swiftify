//
//  AudioEffectsSettingsView.swift
//  Swiftify
//
//  The Audio pane of Settings: the native player's equalizer, colour effects and the live
//  spectrum of what it is playing. Every change is stored and pushed to the running pipeline.
//

import SwiftUI

struct AudioEffectsSettingsView: View {
    @Environment(\.appAccent) private var accent
    @State private var settings = AudioEffectsSettings.load()
    private let spectrum = AudioSpectrumModel.shared

    var body: some View {
        SettingsPage {
            SettingsSection("audio.effects.spectrum", footer: "audio.effects.spectrum.footer") {
                SpectrumBarsView(levels: spectrum.levels, accent: accent)
                    .padding(.horizontal, SettingsStyle.rowInset)
                    .padding(.vertical, 12)
            }

            SettingsSection("audio.effects.equalizer", footer: "audio.effects.equalizer.footer") {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsToggleRow(
                        title: "audio.effects.equalizer.enabled",
                        subtitle: "audio.effects.equalizer.enabled.detail",
                        isOn: Binding(
                            get: { settings.equalizerEnabled },
                            set: { value in
                                updateSettings { $0.equalizerEnabled = value }
                            },
                        ),
                    )

                    SettingsDivider()

                    SettingsMenuRow(
                        title: "audio.effects.preset",
                        options: AudioEQPreset.allCases,
                        optionTitle: \.title,
                        selection: Binding(
                            get: { settings.preset },
                            set: { value in
                                updateSettings {
                                    $0.equalizerEnabled = true
                                    $0.applyPreset(value)
                                }
                            },
                        ),
                    )

                    SettingsDivider()

                    ForEach(0 ..< AudioEffectsSettings.bandCount, id: \.self) { index in
                        EqualizerGainRow(
                            frequency: AudioEffectsSettings.bandFrequencies[index],
                            gain: Binding(
                                get: { Double(settings.bandGains[index]) },
                                set: { value in
                                    updateSettings {
                                        $0.equalizerEnabled = true
                                        $0.bandGains[index] = AudioEffectsSettings.clampedGain(Float(value))
                                    }
                                },
                            ),
                            isEnabled: settings.equalizerEnabled,
                        )

                        if index < AudioEffectsSettings.bandCount - 1 {
                            SettingsDivider()
                        }
                    }

                    SettingsDivider()

                    SettingsToggleRow(
                        title: "audio.effects.auto_preamp",
                        subtitle: "audio.effects.auto_preamp.detail",
                        isOn: Binding(
                            get: { settings.autoPreamp },
                            set: { value in
                                updateSettings { $0.autoPreamp = value }
                            },
                        ),
                    )

                    SettingsDivider()

                    SettingsToggleRow(
                        title: "audio.effects.limiter",
                        subtitle: "audio.effects.limiter.detail",
                        isOn: Binding(
                            get: { settings.limiterEnabled },
                            set: { value in
                                updateSettings { $0.limiterEnabled = value }
                            },
                        ),
                    )
                }
            }

            SettingsSection("audio.effects.effects", footer: "audio.effects.effects.footer") {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 118), spacing: 8)],
                    alignment: .leading,
                    spacing: 8,
                ) {
                    ForEach(AudioEffect.allCases) { effect in
                        EffectChip(
                            title: effect.title,
                            isSelected: settings.effect == effect,
                            accent: accent,
                        ) {
                            updateSettings { $0.effect = effect }
                        }
                    }
                }
                .padding(.horizontal, SettingsStyle.rowInset)
                .padding(.vertical, 12)
            }
        }
        .task {
            let loaded = AudioEffectsSettings.load()
            if loaded != settings {
                settings = loaded
            }
            loaded.save()
            await LibrespotClient.shared.applyAudioEffects()
        }
    }

    /// Applies a change at once — save first so the pipeline's own reload reads it — and pushes
    /// it to the live music chain. Changing a preset or moving a band enables the equalizer, so
    /// the control the user touched has an audible effect even if EQ was off.
    private func updateSettings(_ change: (inout AudioEffectsSettings) -> Void) {
        var updated = settings
        change(&updated)
        updated = updated.sanitized()
        guard updated != settings else { return }
        settings = updated
        updated.save()
        debugLog("AudioSettings", "changed eq=\(updated.equalizerEnabled) effect=\(updated.effect.rawValue) limiter=\(updated.limiterEnabled) gains=\(updated.bandGains)")
        Task { await LibrespotClient.shared.applyAudioEffects() }
    }
}

// MARK: - Spectrum

private struct SpectrumBarsView: View {
    let levels: [Float]
    let accent: Color

    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0 ..< AudioSpectrumModel.bandCount, id: \.self) { index in
                    let level = index < levels.count ? levels[index] : 0
                    let clamped = CGFloat(min(max(level, 0), 1))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(0.45), accent],
                                startPoint: .bottom,
                                endPoint: .top,
                            ),
                        )
                        .frame(height: max(3, geometry.size.height * clamped))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.easeOut(duration: 0.08), value: levels)
        }
        .frame(height: 64)
        .accessibilityHidden(true)
    }
}

// MARK: - Equalizer row

private struct EqualizerGainRow: View {
    let frequency: Float
    @Binding var gain: Double
    let isEnabled: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: Self.label(for: frequency))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)

            Slider(value: $gain, in: -12 ... 12, step: 0.5)
                .controlSize(.small)

            Text(verbatim: String(format: "%+.1f dB", gain))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, SettingsStyle.rowInset)
        .padding(.vertical, 5)
        .opacity(isEnabled ? 1 : 0.55)
    }

    private static func label(for frequency: Float) -> String {
        if frequency >= 1_000 {
            let kilohertz = frequency / 1_000
            return kilohertz == kilohertz.rounded()
                ? "\(Int(kilohertz)) kHz"
                : String(format: "%.1f kHz", kilohertz)
        }
        return "\(Int(frequency)) Hz"
    }
}

// MARK: - Effect chip

private struct EffectChip: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        let shape = Capsule()
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(
                    .regular.tint(isSelected ? accent.opacity(0.28) : nil).interactive(),
                    in: shape,
                )
                .overlay {
                    shape.strokeBorder(
                        isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(Color.primary.opacity(0.10)),
                        lineWidth: isSelected ? 1.5 : 0.75,
                    )
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - Titles

private extension AudioEQPreset {
    var title: LocalizedStringKey {
        switch self {
        case .flat: "audio.effects.preset.flat"
        case .bassBoost: "audio.effects.preset.bass_boost"
        case .trebleBoost: "audio.effects.preset.treble_boost"
        case .vocal: "audio.effects.preset.vocal"
        case .classical: "audio.effects.preset.classical"
        case .electronic: "audio.effects.preset.electronic"
        case .rock: "audio.effects.preset.rock"
        case .pop: "audio.effects.preset.pop"
        }
    }
}

private extension AudioEffect {
    var title: LocalizedStringKey {
        switch self {
        case .none: "audio.effects.effect.none"
        case .underwater: "audio.effects.effect.underwater"
        case .underwaterWave: "audio.effects.effect.underwater_wave"
        case .loFi: "audio.effects.effect.lofi"
        case .telephone: "audio.effects.effect.telephone"
        case .echo: "audio.effects.effect.echo"
        case .chorus: "audio.effects.effect.chorus"
        case .reverb: "audio.effects.effect.reverb"
        }
    }
}
