//
//  PlayPlayTests.swift
//  SwiftifyTests
//
//  PlayPlay streaming cipher reference vectors and seek equivalence.
//

import Foundation
@testable import Swiftify
import Testing

struct PlayPlayTests {
    static var dataDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["PLAYPLAY_DATA_DIR"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Swiftify/PlayPlay/data", isDirectory: true)
    }

    static func hex(_ string: String) -> [UInt8] {
        let characters = Array(string.utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(characters.count / 2)
        var index = 0
        while index + 1 < characters.count {
            let pair = String(bytes: characters[index..<(index + 2)], encoding: .utf8)!
            bytes.append(UInt8(pair, radix: 16)!)
            index += 2
        }
        return bytes
    }

    static func makeEngine() throws -> PlayPlayEngine {
        try PlayPlayEngine(directory: dataDirectory)
    }

    static let responseHex = "0a10000102030405060708090a0b0c0d0e0f120401000000"
    static let keyHex = "b3aca47599dbcc946744cf2d4814f66665b88e63035f09f401000000"
    static let expectedHex = "3bd34baac741ef271af190dd480e4a2463c9ebbd1c641c0df536e78130f4ab5d9a536252a40c7bb4e18bdc605752e613402d3244d96af6f13d896b1b87cb2556"
    static let blockInitialHex = [
        "54ea71b30100000001000000f167b72f54f06a89e57213d97f979767a0bb11ecf48055ad58a747fb4f3f9f2cb231a90698",
        "53b6ff62a64c79dc054365c5226ab085271bbb372ff18f3a56535a88b2d5c4b623119c8fe38b2b870d7ed49d3cf9dc6ab0",
        "8f74e9bd50ff558e92f9b096e89aec59da25589bf25ccf50dbd0499b73751219683e427fc48ca5913361f32ae10b94d924",
        "08b019513cdfd0bbf2dd501d99495fe1f4e5eb4d526c460f4e8db96c3049e521925f8ba72b8570e20d0b814671a7ffe805",
        "f4935a4391eecb37564a99c6ce48a4c66c6c343ffb87d75bd082beb08b26e0e30f45deb9537ea9aed93482e8a72088396f",
        "8161ec316b417fdd96283c4f2d90b3a1d187f1d8f3e94ae7fa1ee4f5a49f71b17beddb66844b5d8005018c0ea8acaa5fef",
        "627e6a3ee25aa908cf2a24298afd0b5713b9e1eb4776856daf3ddf15c9c0d0025e1d220018369d7042d79a480907262b92",
        "8f6455beabc212dcbc27b5bb78bffb73e02e7ac6915bcd540ff7ff981f38cb9511c5ee9c97d3214e77cc8e5033d6f6d479",
        "2ca3537537063056a2e56772a68b6823e604106e17598dad861ae33acec3f0bab7fea54c60c83b990d2f89de7dd546c1f4",
        "b4ca58166c32937cb6c4daa044b06349031b1c0ceaaef8655c254d43b240d251fc943f0a9b45c783f29ef95274bdb83514",
        "1969bff295d6faa5c8c131febc7741dae1627fa460294d565ac661263c6fff1cdb59d5ed71ee1e0d5c684846f32a9c21ca",
        "8d8319cec3fdd1204ef880e9642d0b18233e81cf733b99116727ccc99150efd8a00a8684c00f3adc5b725130f6096e55de",
        "88be15cb22e063df3807a14796161ab7a9908fd3ad8712828e149f7c8b453df59a2ee62ce8e33678a303a279d0c4ddabba",
        "256d35eaaaa8d201cd756532d46c8c697ab197e45f6b9d7e52acbbeb5e4f00c5f106f485133992492f4c342854c2571bb6",
        "afe5ae10f7248a045db040d9333f93b84b4a7bf9989bd7b9531f0cbda6fb029eb2942be2b51de737057d70ec5874b46a08",
        "fc44f0a78942b317c766760e436bf2cd275bf6cf503bd04da3cb4efd3202ea8efc6c296009000000000000000000000000",
    ].joined()

    @Test func `engine reference vector`() throws {
        let engine = try Self.makeEngine()
        let response = Self.hex(Self.responseHex)
        let key = try engine.derive(response)
        #expect(key == Self.hex(Self.keyHex))
        try engine.initCipher(key)
        var data = (0..<64).map { UInt8(truncatingIfNeeded: $0 * 3) }
        try engine.decrypt(offset: 0, data: &data)
        #expect(data == Self.hex(Self.expectedHex))
    }

    @Test func `block reference vector`() throws {
        let initial = Self.hex(Self.blockInitialHex)
        #expect(initial.count == 784)
        let engine = try Self.makeEngine()
        let cipher = PlayPlayCipher(context: initial, tables: engine.tables)
        var data = (0..<64).map { UInt8(truncatingIfNeeded: $0 * 3) }
        try cipher.decrypt(runtime: engine.runtime, offset: 0, data: &data)
        #expect(data == Self.hex(Self.expectedHex))
    }

    @Test func `seek and piecewise match sequential`() throws {
        let response = Self.hex(Self.responseHex)
        let total = 1_100_000
        let original = (0..<total).map { UInt8(truncatingIfNeeded: $0 * 31 + 7) }
        let clock = ContinuousClock()

        let first = try Self.makeEngine()
        let key1 = try first.derive(response)
        try first.initCipher(key1)
        var whole = original
        let wholeTime = try clock.measure {
            try first.decrypt(offset: 0, data: &whole)
        }

        let second = try Self.makeEngine()
        let key2 = try second.derive(response)
        #expect(key1 == key2)
        try second.initCipher(key2)

        let plan: [(Int, Int)] = [
            (900_000, 13_337),
            (17, 500),
            (1_099_000, 999),
            (1_000, 500_000),
            (0, 16),
            (1_002, 700_000),
            (500_000, 400_000),
        ]
        var pieceTime = Duration.zero
        for (position, length) in plan {
            guard position < total else { continue }
            let end = min(position + length, total)
            var buffer = Array(original[position..<end])
            pieceTime += try clock.measure {
                try second.decrypt(offset: UInt64(position), data: &buffer)
            }
            #expect(buffer == Array(whole[position..<end]))
        }
        print("PlayPlay timings: sequential whole=\(wholeTime) piecewise=\(pieceTime)")
    }

    @Test func `empty data is a no-op`() throws {
        let engine = try Self.makeEngine()
        let key = try engine.derive(Self.hex(Self.responseHex))
        try engine.initCipher(key)
        var empty: [UInt8] = []
        try engine.decrypt(offset: 123_456, data: &empty)
        #expect(empty.isEmpty)

        var data = (0..<64).map { UInt8(truncatingIfNeeded: $0 * 3) }
        try engine.decrypt(offset: 0, data: &data)
        #expect(data == Self.hex(Self.expectedHex))
    }

    @Test func `cipher must be initialized before decrypt`() throws {
        let engine = try Self.makeEngine()
        var data = [UInt8](repeating: 0, count: 16)
        #expect(throws: PlayPlayError.self) {
            try engine.decrypt(offset: 0, data: &data)
        }
        #expect(data == [UInt8](repeating: 0, count: 16))
    }

    /// The app runs this initializer: all four resources must resolve from its bundle, including
    /// `imports.txt`, which Xcode treats as source rather than a resource when named `.inc`.
    @Test func `bundled engine loads its resources`() throws {
        let engine = try PlayPlayEngine()
        let key = try engine.derive(Self.hex(Self.responseHex))
        #expect(key == Self.hex(Self.keyHex))
    }
}
