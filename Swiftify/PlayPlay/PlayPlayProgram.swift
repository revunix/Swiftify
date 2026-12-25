import Foundation

nonisolated struct PlayPlayVarnode {
    var space: UInt8 = 0
    var size: UInt8 = 0
    var offset: UInt64 = 0
}

nonisolated struct PlayPlayOperation {
    var opcode: UInt8
    var output: PlayPlayVarnode
    var input0: PlayPlayVarnode
    var input1: PlayPlayVarnode
    var input2: PlayPlayVarnode
}

nonisolated struct PlayPlayInstruction {
    var address: UInt64
    var opsStart: UInt32
    var opsCount: UInt16
    var size: UInt8
}

nonisolated struct PlayPlayPackedOperation {
    var opcode: UInt8
    var n0: UInt16
    var n1: UInt16
    var n2: UInt16
    var n3: UInt16
}

/// The packed SPCP1 operation program.
nonisolated final class PlayPlayProgram: @unchecked Sendable {
    let instructions: [PlayPlayInstruction]
    let operations: [PlayPlayPackedOperation]
    let nodes: [PlayPlayVarnode]

    init(instructions: [PlayPlayInstruction], operations: [PlayPlayPackedOperation], nodes: [PlayPlayVarnode]) {
        self.instructions = instructions
        self.operations = operations
        self.nodes = nodes
    }

    @inline(__always)
    func operation(_ index: Int) -> PlayPlayOperation {
        let operation = operations[index]
        return PlayPlayOperation(
            opcode: operation.opcode,
            output: nodes[Int(operation.n0)],
            input0: nodes[Int(operation.n1)],
            input1: nodes[Int(operation.n2)],
            input2: nodes[Int(operation.n3)]
        )
    }

    @inline(__always)
    func find(_ pc: UInt64) -> Int? {
        var low = 0
        var high = instructions.count
        while low < high {
            let mid = (low + high) >> 1
            let address = instructions[mid].address
            if address < pc {
                low = mid + 1
            } else if address > pc {
                high = mid
            } else {
                return mid
            }
        }
        return nil
    }
}

nonisolated final class PlayPlayProgramParser {
    private static let spaceUnique: UInt8 = 4

    private struct NodeIds {
        var keys: [UInt8]
        var ids: [UInt16]

        init() {
            keys = [UInt8](repeating: 0, count: (1 << 16) * 10)
            ids = [UInt16](repeating: UInt16.max, count: 1 << 16)
        }

        @inline(__always)
        static func slot(_ key: [UInt8], _ keyStart: Int) -> Int {
            var a: UInt64 = 0
            for i in 0..<8 {
                a |= UInt64(key[keyStart + i]) << (UInt64(i) * 8)
            }
            let b = UInt64(key[keyStart + 8]) | UInt64(key[keyStart + 9]) << 8
            var x = a ^ (b &* 0x9e37_79b9_7f4a_7c15)
            x ^= x >> 30
            x = x &* 0xbf58_476d_1ce4_e5b9
            x ^= x >> 27
            return Int(x & 0xffff)
        }

        mutating func insert(_ key: [UInt8], _ keyStart: Int, id: UInt16) {
            var index = Self.slot(key, keyStart)
            while ids[index] != UInt16.max {
                index = (index + 1) & 0xffff
            }
            let base = index * 10
            for i in 0..<10 {
                keys[base + i] = key[keyStart + i]
            }
            ids[index] = id
        }

        @inline(__always)
        private func matches(_ slot: Int, _ key: [UInt8], _ keyStart: Int) -> Bool {
            let base = slot * 10
            for i in 0..<10 where keys[base + i] != key[keyStart + i] {
                return false
            }
            return true
        }

        mutating func intern(_ key: [UInt8], _ keyStart: Int, _ nodes: inout [PlayPlayVarnode]) throws -> UInt16 {
            var index = Self.slot(key, keyStart)
            while true {
                let id = ids[index]
                if id == UInt16.max {
                    let space = key[keyStart]
                    let size = key[keyStart + 1]
                    let offset = UInt64(key[keyStart + 2])
                        | UInt64(key[keyStart + 3]) << 8
                        | UInt64(key[keyStart + 4]) << 16
                        | UInt64(key[keyStart + 5]) << 24
                        | UInt64(key[keyStart + 6]) << 32
                        | UInt64(key[keyStart + 7]) << 40
                        | UInt64(key[keyStart + 8]) << 48
                        | UInt64(key[keyStart + 9]) << 56
                    guard space <= PlayPlayProgramParser.spaceUnique,
                          size == 0 || size == 1 || size == 2 || size == 4 || size == 8 || size == 16 else {
                        throw PlayPlayError("invalid operand")
                    }
                    guard nodes.count < Int(UInt16.max) else {
                        throw PlayPlayError("too many distinct operands")
                    }
                    let next = UInt16(nodes.count)
                    nodes.append(PlayPlayVarnode(space: space, size: size, offset: offset))
                    let base = index * 10
                    for i in 0..<10 {
                        keys[base + i] = key[keyStart + i]
                    }
                    ids[index] = next
                    return next
                }
                if matches(index, key, keyStart) {
                    return id
                }
                index = (index + 1) & 0xffff
            }
        }
    }

    static func parse(decompressed bytes: [UInt8]) throws -> PlayPlayProgram {
        var position = 0
        let byteCount = bytes.count
        func take(_ count: Int) throws -> Int {
            guard count >= 0, position + count <= byteCount else {
                throw PlayPlayError("truncated operation program")
            }
            let start = position
            position += count
            return start
        }
        let header = try take(13)
        guard bytes[header] == 0x53, bytes[header + 1] == 0x50, // S P
              bytes[header + 2] == 0x43, bytes[header + 3] == 0x50, // C P
              bytes[header + 4] == 0x31 else {
            throw PlayPlayError("invalid operation program")
        }
        let instructionCount = Int(UInt32(bytes[header + 5])
            | UInt32(bytes[header + 6]) << 8
            | UInt32(bytes[header + 7]) << 16
            | UInt32(bytes[header + 8]) << 24)
        let operationCount = Int(UInt32(bytes[header + 9])
            | UInt32(bytes[header + 10]) << 8
            | UInt32(bytes[header + 11]) << 16
            | UInt32(bytes[header + 12]) << 24)
        guard instructionCount <= 1_000_000 else {
            throw PlayPlayError("invalid operation program")
        }
        var instructions: [PlayPlayInstruction] = []
        instructions.reserveCapacity(instructionCount)
        var operations: [PlayPlayPackedOperation] = []
        operations.reserveCapacity(operationCount)
        var nodes: [PlayPlayVarnode] = []
        nodes.reserveCapacity(30_000)
        nodes.append(PlayPlayVarnode())
        var ids = NodeIds()
        let zeroKey = [UInt8](repeating: 0, count: 10)
        ids.insert(zeroKey, 0, id: 0)
        var previous: UInt64?
        for index in 0..<instructionCount {
            let raw = try take(13)
            let address = UInt64(bytes[raw])
                | UInt64(bytes[raw + 1]) << 8
                | UInt64(bytes[raw + 2]) << 16
                | UInt64(bytes[raw + 3]) << 24
                | UInt64(bytes[raw + 4]) << 32
                | UInt64(bytes[raw + 5]) << 40
                | UInt64(bytes[raw + 6]) << 48
                | UInt64(bytes[raw + 7]) << 56
            let size = bytes[raw + 8]
            let opsCount = UInt16(bytes[raw + 9]) | UInt16(bytes[raw + 10]) << 8
            let reserved = UInt16(bytes[raw + 11]) | UInt16(bytes[raw + 12]) << 8
            guard reserved == 0 else {
                throw PlayPlayError("invalid instruction header \(index): reserved=\(reserved)")
            }
            if let last = previous, address <= last {
                throw PlayPlayError("unsorted or duplicate instruction address \(String(address, radix: 16))")
            }
            previous = address
            let opsStart = UInt32(operations.count)
            for _ in 0..<opsCount {
                let head = try take(2)
                let opcode = bytes[head]
                let inputs = bytes[head + 1]
                guard opcode <= 46, inputs <= 3 else {
                    throw PlayPlayError("invalid operation")
                }
                let operands = try take(10 * (Int(inputs) + 1))
                var packed = PlayPlayPackedOperation(opcode: opcode, n0: 0, n1: 0, n2: 0, n3: 0)
                for slot in 0...Int(inputs) {
                    let id = try ids.intern(bytes, operands + slot * 10, &nodes)
                    switch slot {
                    case 0: packed.n0 = id
                    case 1: packed.n1 = id
                    case 2: packed.n2 = id
                    default: packed.n3 = id
                    }
                }
                operations.append(packed)
            }
            instructions.append(PlayPlayInstruction(
                address: address,
                opsStart: opsStart,
                opsCount: opsCount,
                size: size
            ))
        }
        guard operations.count == operationCount else {
            throw PlayPlayError("operation count mismatch: \(operations.count) vs \(operationCount)")
        }
        guard position == byteCount else {
            throw PlayPlayError("unexpected bytes in operation program")
        }
        return PlayPlayProgram(instructions: instructions, operations: operations, nodes: nodes)
    }
}

/// Parses the program once and reuses it across engines.
nonisolated final class PlayPlayProgramCache: @unchecked Sendable {
    static let shared = PlayPlayProgramCache()

    private let lock = NSLock()
    private var cached: (fingerprint: UInt64, program: PlayPlayProgram)?

    private init() {}

    private static func fingerprint(_ data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ byte: UInt8) {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        mix(0x50)
        for value in [data.count] + [data.count >> 8, data.count >> 16, data.count >> 24, data.count >> 32] {
            mix(UInt8(truncatingIfNeeded: value))
        }
        let prefixCount = min(data.count, 64)
        for i in 0..<prefixCount {
            mix(data[data.startIndex + i])
        }
        let suffixStart = max(data.count - 64, 0)
        let suffixCount = data.count - suffixStart
        for i in 0..<suffixCount {
            mix(data[data.startIndex + suffixStart + i])
        }
        return hash
    }

    func program(for data: Data) throws -> PlayPlayProgram {
        let print = Self.fingerprint(data)
        lock.lock()
        defer { lock.unlock() }
        if let cached = cached, cached.fingerprint == print {
            return cached.program
        }
        let decompressed = try PlayPlayGzip.shared.decompress(data)
        let program = try PlayPlayProgramParser.parse(decompressed: decompressed)
        cached = (print, program)
        return program
    }

    /// Returns the cached program if available.
    func cachedProgram() -> PlayPlayProgram? {
        lock.lock()
        defer { lock.unlock() }
        return cached?.program
    }
}
