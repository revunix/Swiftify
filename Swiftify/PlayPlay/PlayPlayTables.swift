import Foundation

/// Static whitebox tables used by the PlayPlay Ogg block transform.
nonisolated final class PlayPlayTables: @unchecked Sendable {
    private let words: [UInt32]

    init(data: Data) throws {
        let expectedCount = 29440
        guard data.count == expectedCount * 4 else {
            throw PlayPlayError("tables: expected \(expectedCount * 4) bytes, got \(data.count)")
        }
        var table = [UInt32](repeating: 0, count: expectedCount)
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for i in 0..<expectedCount {
                let offset = i * 4
                table[i] = UInt32(bytes[offset])
                    | UInt32(bytes[offset + 1]) << 8
                    | UInt32(bytes[offset + 2]) << 16
                    | UInt32(bytes[offset + 3]) << 24
            }
        }
        self.words = table
    }

    @inline(__always)
    func table(_ address: UInt32, _ index: UInt32) -> UInt32 {
        words[Int((address &- 0x5d01a8) / 4 + index)]
    }
}
