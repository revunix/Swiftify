//
//  SpeakersView.swift
//  Swiftify
//
//  "Playing On": the Connect devices playback can move to, as cards
//

import SwiftUI

struct SpeakersView: View {
    @Environment(PlayerModel.self) private var player
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SoloistEngine.setUpKey) private var soloistIsSetUp = false

    /// Wide enough for a device's name and its volume without wrapping.
    private static let cardMinimum: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if player.devices.isEmpty {
                    ContentUnavailableView {
                        Label("speakers.empty", systemImage: "hifispeaker.slash")
                    } description: {
                        Text("speakers.empty_hint")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
                } else {
                    SectionHeader(Text("speakers.spotify_connect"))

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: Self.cardMinimum), spacing: 16, alignment: .top)],
                        spacing: 16,
                    ) {
                        ForEach(player.devices) { device in
                            DeviceCard(device: device, isThisMac: device.id == player.thisMacDeviceId)
                        }
                    }
                    .padding(.horizontal, 28)

                    Text("speakers.spotify_connect_hint")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 28)
                        .padding(.top, 10)
                }

                if !soloistIsSetUp {
                    soloistCard
                        .padding(.horizontal, 28)
                        .padding(.top, 18)
                }

                SectionHeader(Text("speakers.spotify_connection"))
                ConnectionCard {
                    await playbackViewModel.forceReinitialize()
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
        }
        .playerBarClearance()
    }

    /// Soloist is what this Mac plays with, so without it this Mac is absent from the cards
    /// above — the absence is the indicator, and this is the way to where it is set up.
    private var soloistCard: some View {
        Button {
            openSettings()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "laptopcomputer.slash")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text("speakers.set_up_soloist")
                        .font(.headline)
                    Text("speakers.soloist_hint")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassCard(cornerRadius: 14)
    }
}

/// A Connect device as a card: its symbol, its name over its type, a tick while it plays, and its
/// volume once it does. A click moves playback to it.
struct DeviceCard: View {
    let device: Device
    let isThisMac: Bool

    @Environment(DeviceService.self) private var deviceService
    @Environment(PlaybackViewModel.self) private var playbackViewModel
    @Environment(\.appAccent) private var accent

    /// "This Mac" for this Mac, the device's type otherwise.
    private var typeName: String {
        isThisMac
            ? String(localized: "device_type.this_mac")
            : deviceService.deviceTypeName(for: device.type)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Task {
                    _ = await deviceService.transferPlayback(to: device)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: deviceService.deviceIcon(for: device.type))
                        .font(.system(size: 20))
                        .foregroundStyle(device.isActive ? Color.white : Color.primary)
                        .frame(width: 44, height: 44)
                        .background(
                            device.isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                            in: .rect(cornerRadius: 10),
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name)
                            .font(.headline)
                            .lineLimit(1)
                        Group {
                            if device.isActive {
                                Text("speakers.type_active \(typeName)")
                            } else {
                                Text(verbatim: typeName)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }

                    Spacer()

                    if device.isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.tint)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(device.isRestricted)

            if device.isActive {
                volume
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 14, tint: device.isActive ? accent.opacity(0.18) : nil)
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(device.isActive ? AnyShapeStyle(.tint.opacity(0.45)) : AnyShapeStyle(.clear))
        }
        .opacity(device.isRestricted ? 0.5 : 1)
    }

    /// The active device's volume: `PlaybackViewModel.sliderVolume`, greyed where the device
    /// controls its own.
    private var volume: some View {
        let percent = playbackViewModel.sliderVolume
        return Slider(
            value: Binding(
                get: { percent },
                set: { playbackViewModel.setVolumeFromSlider($0) },
            ),
            in: 0 ... 1,
        ) {
            Text("volume.title")
        } minimumValueLabel: {
            // Both labels are one type, so the symbol goes in a `Text` too.
            Text(Image(systemName: "speaker.wave.2.fill"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } maximumValueLabel: {
            Text(percent, format: .percent.precision(.fractionLength(0)))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .labelsHidden()
        .controlSize(.small)
        .disabled(playbackViewModel.sliderRefused)
        .help(playbackViewModel.sliderRefused ? Text("volume.device_controls_itself \(device.name)") : Text("volume.title"))
    }
}
