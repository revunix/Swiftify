//
//  AudioSpectrum.swift
//  Swiftify
//
//  The live spectrum shown in Audio settings: a vDSP FFT of the main mixer tap folded into
//  sixteen normalized bands, published on a shared MainActor observable model.
//

import Accelerate
import AVFoundation
import Foundation
import Observation

// MARK: - Shared model

/// The sixteen band levels the settings pane draws. A shared MainActor instance lets the audio
/// tap publish without either side retaining the engine or pipeline.
@MainActor
@Observable
final class AudioSpectrumModel {
    static let shared = AudioSpectrumModel()

    static let bandCount = AudioSpectrumAnalyzer.bandCount

    private(set) var levels: [Float] = Array(repeating: 0, count: AudioSpectrumAnalyzer.bandCount)

    private init() {}

    func update(_ newLevels: [Float]) {
        guard newLevels.count == Self.bandCount else { return }
        guard newLevels != levels else { return }
        levels = newLevels
    }

    func clear() {
        guard levels.contains(where: { $0 != 0 }) else { return }
        levels = Array(repeating: 0, count: Self.bandCount)
    }
}

// MARK: - Analyzer

/// Real-time spectrum analyzer for the tap thread. Owns its vDSP DFT setup and scratch arrays;
/// `analyze` is called only from the single mixer tap callback.
nonisolated final class AudioSpectrumAnalyzer: @unchecked Sendable {
    static let bandCount = 16

    private let fftSize: Int
    private let dftSetup: vDSP_DFT_Setup?
    private let window: [Float]
    private var inputReal: [Float]
    private var inputImag: [Float]
    private var outputReal: [Float]
    private var outputImag: [Float]

    init() {
        let size = 2048
        fftSize = size
        dftSetup = vDSP_DFT_zop_CreateSetup(
            nil,
            vDSP_Length(size),
            vDSP_DFT_Direction.FORWARD,
        )
        window = (0 ..< size).map { index in
            Float(0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(size - 1)))
        }
        inputReal = Array(repeating: 0, count: size)
        inputImag = Array(repeating: 0, count: size)
        outputReal = Array(repeating: 0, count: size)
        outputImag = Array(repeating: 0, count: size)
    }

    deinit {
        if let dftSetup {
            vDSP_DFT_DestroySetup(dftSetup)
        }
    }

    /// A mono mix of the buffer, windowed and transformed, then folded into sixteen log-spaced
    /// bands from 30 Hz to 16 kHz and normalized to 0...1 between -70 dB and -5 dB.
    func analyze(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let zeroLevels = Array(repeating: Float(0), count: Self.bandCount)
        guard let dftSetup,
              let channelData = buffer.floatChannelData,
              buffer.frameLength > 0
        else {
            return zeroLevels
        }

        let sampleRate = buffer.format.sampleRate
        guard sampleRate > 0 else { return zeroLevels }

        let size = fftSize
        let availableFrames = min(Int(buffer.frameLength), size)
        let channelCount = max(Int(buffer.format.channelCount), 1)
        let interleaved = buffer.format.isInterleaved
        let stride = max(buffer.stride, 1)

        for index in 0 ..< size {
            var sample: Float = 0
            if index < availableFrames {
                if interleaved {
                    sample = channelData[0][index * stride]
                } else {
                    let channels = min(channelCount, 2)
                    for channel in 0 ..< channels {
                        sample += channelData[channel][index]
                    }
                    sample /= Float(channels)
                }
            }
            inputReal[index] = sample * window[index]
            inputImag[index] = 0
        }

        inputReal.withUnsafeBufferPointer { realIn in
            inputImag.withUnsafeBufferPointer { imagIn in
                outputReal.withUnsafeMutableBufferPointer { realOut in
                    outputImag.withUnsafeMutableBufferPointer { imagOut in
                        vDSP_DFT_Execute(
                            dftSetup,
                            realIn.baseAddress!,
                            imagIn.baseAddress!,
                            realOut.baseAddress!,
                            imagOut.baseAddress!,
                        )
                    }
                }
            }
        }

        let minFrequency = 30.0
        let maxFrequency = min(16_000.0, sampleRate * 0.45)
        guard maxFrequency > minFrequency else { return zeroLevels }

        let bandRatio = pow(maxFrequency / minFrequency, 1.0 / Double(Self.bandCount))
        let binWidth = sampleRate / Double(size)
        let half = size / 2
        let amplitudeScale = 4.0 / Float(size)
        var levels = [Float](repeating: 0, count: Self.bandCount)

        for band in 0 ..< Self.bandCount {
            let lowFrequency = minFrequency * pow(bandRatio, Double(band))
            let highFrequency = minFrequency * pow(bandRatio, Double(band + 1))
            let lowBin = min(max(1, Int(lowFrequency / binWidth)), half - 1)
            let highBin = min(max(lowBin + 1, Int(highFrequency / binWidth)), half)

            var power: Float = 0
            let binCount = highBin - lowBin
            guard binCount > 0 else { continue }
            for bin in lowBin ..< highBin {
                let real = outputReal[bin]
                let imaginary = outputImag[bin]
                power += real * real + imaginary * imaginary
            }

            let magnitude = sqrt(power / Float(binCount)) * amplitudeScale
            let decibels = 20.0 * log10(max(magnitude, 1e-6))
            let normalized = (decibels + 70.0) / 65.0
            levels[band] = Float(min(max(normalized, 0.0), 1.0))
        }

        return levels
    }
}
