import Foundation

/// Stateful PlayPlay stream cipher context.
nonisolated final class PlayPlayCipher {
    private let tables: PlayPlayTables
    private var header: [UInt8]
    private var state: [UInt8]
    private var counter: [UInt8]
    private var currentBlock: UInt64

    init(context: [UInt8], tables: PlayPlayTables) {
        self.tables = tables
        self.header = Array(context[0..<12])
        self.state = Array(context[12..<(12 + 744)])
        self.counter = Array(context[0x2f4..<0x304])
        self.currentBlock = Self.readU64(context, 0x308)
    }

    private static func readU64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(bytes[offset + i]) << (UInt64(i) * 8)
        }
        return value
    }

    private func load(context: [UInt8]) {
        for i in 0..<12 {
            header[i] = context[i]
        }
        for i in 0..<744 {
            state[i] = context[12 + i]
        }
        for i in 0..<16 {
            counter[i] = context[0x2f4 + i]
        }
        currentBlock = Self.readU64(context, 0x308)
    }

    func context() -> [UInt8] {
        var context = [UInt8](repeating: 0, count: 784)
        for i in 0..<12 {
            context[i] = header[i]
        }
        for i in 0..<744 {
            context[12 + i] = state[i]
        }
        for i in 0..<16 {
            context[0x2f4 + i] = counter[i]
        }
        for i in 0..<8 {
            context[0x308 + i] = UInt8(truncatingIfNeeded: currentBlock >> (UInt64(i) * 8))
        }
        return context
    }

    private func applyTransformContext(runtime: PlayPlayPcodeRuntime) throws {
        let current = context()
        try runtime.setCipherState(current)
        try runtime.transformCipher()
        let updated = try runtime.cipherState()
        load(context: updated)
    }

    private func advance(runtime: PlayPlayPcodeRuntime) throws {
        let old = Int16(bitPattern: UInt16(state[736]) | UInt16(state[737]) << 8)
        if old == 0 {
            try applyTransformContext(runtime: runtime)
            return
        }
        let decremented = UInt16(bitPattern: old &- 1)
        state[736] = UInt8(truncatingIfNeeded: decremented)
        state[737] = UInt8(truncatingIfNeeded: decremented >> 8)
        state[15] = state[0xe0 + Int(state[15])]
        if UInt8(truncatingIfNeeded: old) == 0 {
            state[14] = state[0x1e0 + Int(state[14])]
        }
    }

    func decrypt(runtime: PlayPlayPcodeRuntime, offset: UInt64, data: inout [UInt8]) throws {
        if data.isEmpty { return }
        let block = offset >> 4
        if block != currentBlock {
            let current = context()
            try runtime.setCipherState(current)
            try runtime.seekCipher(block: block)
            let updated = try runtime.cipherState()
            load(context: updated)
            currentBlock = block
        }
        var position = Int(offset & 15)
        var pos = 0
        while pos < data.count {
            let available = 16 - position
            let count = min(available, data.count - pos)
            for i in 0..<count {
                data[pos + i] ^= counter[position + i]
            }
            pos += count
            position = 0
            if count == available && pos < data.count {
                PlayPlayBlock.transform(state: state, out: &counter, tables: tables)
                try advance(runtime: runtime)
                currentBlock = currentBlock &+ 1
            }
        }
    }
}
