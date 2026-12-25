import Foundation

/// Nested bytecode VM used by the PlayPlay key schedule.
///
/// Decoder and handler semantics follow the clean-room handlers from
/// SpotiRip-Runtime resources, restricted to the opcodes reached by the
/// PlayPlay derive/init/seek/transform paths.
nonisolated enum PlayPlayNestedVM {
    static let v310: UInt64 = 0x164e310
    static let v400: UInt64 = 0x164e400
    static let v720: UInt64 = 0x25ad720
    static let v810: UInt64 = 0x25ad810

    @inline(__always)
    static func rol24(_ value: UInt32) -> UInt32 {
        (value &<< 24) | (value &>> 8)
    }

    @inline(__always)
    static func rotateLeft32(_ value: UInt32, _ count: UInt32) -> UInt32 {
        count == 0 ? value : ((value &<< count) | (value &>> (32 - count)))
    }

    @inline(__always)
    static func rotateLeft64(_ value: UInt64, _ count: UInt64) -> UInt64 {
        count == 0 ? value : ((value &<< count) | (value &>> (64 - count)))
    }

    static func decode(variant: UInt64, source: [UInt8], key initialKey: UInt32) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: source.count)
        var first: UInt32
        var second: UInt32
        let initial: UInt32
        let increment: UInt32
        switch variant {
        case v310:
            first = 0xcfa8c13d
            second = 0x9f51827a
            initial = 0
            increment = 0
        case v400:
            first = 0xa366bdd9
            second = 0x46cd7bb2
            initial = 0
            increment = 0
        case v720:
            first = 0x131f594b
            second = 0
            initial = 0x131f594b
            increment = 0x263eb296
        default:
            first = 0x3051f3a1
            second = 0
            initial = 0x3051f3a1
            increment = 0x60a3e742
        }
        var key = initialKey
        var offset = 0
        while offset + 1 < source.count {
            output[offset] = source[offset] ^ UInt8(truncatingIfNeeded: key)
            key = rol24(key) ^ first
            output[offset + 1] = source[offset + 1] ^ UInt8(truncatingIfNeeded: key)
            switch variant {
            case v310:
                key = rol24(key) ^ (first &- 0x30573ec3)
                first = first &+ second
            case v400:
                key = rol24(key) ^ second
                first = first &+ 0x46cd7bb2
                second = second &+ 0x46cd7bb2
            default:
                key = rol24(key) ^ (first &+ initial)
                first = first &+ increment
            }
            offset += 2
        }
        if offset < source.count {
            output[offset] = source[offset] ^ UInt8(truncatingIfNeeded: key)
        }
        return output
    }

    private final class Context {
        let program: [UInt8]
        var cursor: Int = 0
        let memory: PlayPlayMemory
        let state: UInt64

        init(program: [UInt8], memory: PlayPlayMemory, state: UInt64) {
            self.program = program
            self.memory = memory
            self.state = state
        }

        func registersPointer() throws -> UInt64 {
            try memory.readU64(state)
        }

        func memoryBase() throws -> UInt64 {
            try memory.readU64(state + 8)
        }

        func key() throws -> UInt32 {
            try memory.readU32(state + 0x10)
        }

        func readI16() throws -> Int64 {
            guard cursor + 2 <= program.count else {
                throw PlayPlayError("nested vm truncated")
            }
            let value = Int16(bitPattern: UInt16(program[cursor]) | UInt16(program[cursor + 1]) << 8)
            cursor += 2
            return Int64(value)
        }

        func readU16() throws -> UInt16 {
            guard cursor + 2 <= program.count else {
                throw PlayPlayError("nested vm truncated")
            }
            let value = UInt16(program[cursor]) | UInt16(program[cursor + 1]) << 8
            cursor += 2
            return value
        }

        func readI32() throws -> Int32 {
            guard cursor + 4 <= program.count else {
                throw PlayPlayError("nested vm truncated")
            }
            let value = UInt32(program[cursor])
                | UInt32(program[cursor + 1]) << 8
                | UInt32(program[cursor + 2]) << 16
                | UInt32(program[cursor + 3]) << 24
            cursor += 4
            return Int32(bitPattern: value)
        }

        func readU32() throws -> UInt32 {
            guard cursor + 4 <= program.count else {
                throw PlayPlayError("nested vm truncated")
            }
            let value = UInt32(program[cursor])
                | UInt32(program[cursor + 1]) << 8
                | UInt32(program[cursor + 2]) << 16
                | UInt32(program[cursor + 3]) << 24
            cursor += 4
            return value
        }

        func readI64() throws -> Int64 {
            guard cursor + 8 <= program.count else {
                throw PlayPlayError("nested vm truncated")
            }
            var value: UInt64 = 0
            for i in 0..<8 {
                value |= UInt64(program[cursor + i]) << (UInt64(i) * 8)
            }
            cursor += 8
            return Int64(bitPattern: value)
        }

        func readU64() throws -> UInt64 {
            guard cursor + 8 <= program.count else {
                throw PlayPlayError("nested vm truncated")
            }
            var value: UInt64 = 0
            for i in 0..<8 {
                value |= UInt64(program[cursor + i]) << (UInt64(i) * 8)
            }
            cursor += 8
            return value
        }

        @inline(__always)
        static func registerAddress(_ registers: UInt64, _ index: Int64) -> UInt64 {
            registers &+ UInt64(bitPattern: index &* 4)
        }

        func read32(_ registers: UInt64, _ index: Int64) throws -> UInt32 {
            try memory.readU32(Self.registerAddress(registers, index))
        }

        func write32(_ registers: UInt64, _ index: Int64, _ value: UInt32) throws {
            try memory.writeU32(Self.registerAddress(registers, index), value)
        }

        func read64(_ registers: UInt64, _ index: Int64) throws -> UInt64 {
            try memory.readU64(Self.registerAddress(registers, index))
        }

        func write64(_ registers: UInt64, _ index: Int64, _ value: UInt64) throws {
            try memory.writeU64(Self.registerAddress(registers, index), value)
        }

        func step(variant: UInt64, opcode: UInt8) throws {
            switch (variant, opcode) {
            case (PlayPlayNestedVM.v310, 0x07): // AND32
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index) & read32(registers, index + 1)
                try write32(registers, index, value)
            case (PlayPlayNestedVM.v310, 0x09), (PlayPlayNestedVM.v400, 0x09): // ADD32
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index) &+ read32(registers, index + 1)
                try write32(registers, index, value)
            case (PlayPlayNestedVM.v310, 0x0b): // ROL32
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index)
                let count = UInt32(try read32(registers, index + 1) & 0xff) & 0x1f
                try write32(registers, index, PlayPlayNestedVM.rotateLeft32(value, count))
            case (PlayPlayNestedVM.v400, 0x16): // OR64
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index) | read64(registers, index + 2)
                try write64(registers, index, value)
            case (PlayPlayNestedVM.v310, 0x1a), (PlayPlayNestedVM.v400, 0x1a): // MULADD64
                let destination = try readI16()
                let source = try readI16()
                let multiplier = UInt64(bitPattern: try readI64())
                let addend = UInt64(bitPattern: try readI64())
                let registers = try registersPointer()
                let value = multiplier &* (try read64(registers, source)) &+ addend
                try write64(registers, destination, value)
            case (PlayPlayNestedVM.v310, 0x22), (PlayPlayNestedVM.v400, 0x22): // MULADD64
                let first = try readI16()
                let second = try readI16()
                let multiplier = UInt64(bitPattern: try readI64())
                let addend = UInt64(bitPattern: try readI64())
                let registers = try registersPointer()
                let value = multiplier &* (try read64(registers, first)) &+ addend
                try write64(registers, second, value)
            case (PlayPlayNestedVM.v310, 0x34), (PlayPlayNestedVM.v400, 0x34): // AND64
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index) & read64(registers, index + 2)
                try write64(registers, index, value)
            case (PlayPlayNestedVM.v310, 0x37): // STORE8
                let source = try readI16()
                let immediate = try readU32()
                let registers = try registersPointer()
                let base = try memoryBase()
                let address = base &+ UInt64(immediate) &+ UInt64(try read32(registers, source))
                let value = try memory.readU8(Self.registerAddress(registers, source) &+ 4)
                try memory.writeU8(address, value)
            case (PlayPlayNestedVM.v310, 0x42), (PlayPlayNestedVM.v400, 0x42): // MULADD32
                let destination = try readI16()
                let source = try readI16()
                let multiplier = UInt32(bitPattern: try readI32())
                let addend = UInt32(bitPattern: try readI32())
                let registers = try registersPointer()
                let value = multiplier &* (try read32(registers, source)) &+ addend
                try write32(registers, destination, value)
            case (PlayPlayNestedVM.v310, 0x4a), (PlayPlayNestedVM.v400, 0x4a): // MULADD64 with key
                let destination = try readI16()
                let immediate32 = try readU32()
                let immediate64 = UInt64(bitPattern: try readI64())
                let registers = try registersPointer()
                let key = try key()
                let value = UInt64(key) &* UInt64(immediate32) &+ immediate64
                try write64(registers, destination, value)
            case (PlayPlayNestedVM.v310, 0x57), (PlayPlayNestedVM.v400, 0x57): // STORE32 output
                let source = try readI16()
                let registers = try registersPointer()
                let outPointer = try memory.readU64(state + 24)
                let value = try read32(registers, source)
                try memory.writeU32(outPointer, value)
            case (PlayPlayNestedVM.v310, 0x54), (PlayPlayNestedVM.v400, 0x54): // STORE32
                let source = try readI16()
                let immediate = try readU32()
                let registers = try registersPointer()
                let base = try memoryBase()
                let address = base &+ UInt64(immediate) &+ UInt64(try read32(registers, source))
                let value = try read32(registers, source + 1)
                try memory.writeU32(address, value)
            case (PlayPlayNestedVM.v310, 0x5d): // STORE64
                let source = try readI16()
                let immediate = try readU32()
                let registers = try registersPointer()
                let base = try memoryBase()
                let address = base &+ UInt64(immediate) &+ UInt64(try read32(registers, source))
                let value = try read64(registers, source + 1)
                try memory.writeU64(address, value)
            case (PlayPlayNestedVM.v310, 0x5b), (PlayPlayNestedVM.v400, 0x5b): // ADD64
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index) &+ read64(registers, index + 2)
                try write64(registers, index, value)
            case (PlayPlayNestedVM.v310, 0x69), (PlayPlayNestedVM.v310, 0x9a),
                 (PlayPlayNestedVM.v400, 0x69), (PlayPlayNestedVM.v400, 0x9a): // MULADD32
                let first = try readI16()
                let second = try readI16()
                let multiplier = UInt32(bitPattern: try readI32())
                let addend = UInt32(bitPattern: try readI32())
                let registers = try registersPointer()
                let value = multiplier &* (try read32(registers, first)) &+ addend
                try write32(registers, second, value)
            case (PlayPlayNestedVM.v310, 0x76): // LOAD8
                let source = try readI16()
                let immediate = try readU32()
                let registers = try registersPointer()
                let base = try memoryBase()
                let old = try read32(registers, source)
                try write32(registers, source, 0)
                let address = base &+ UInt64(immediate) &+ UInt64(old)
                let byte = try memory.readU8(address)
                try memory.writeU8(Self.registerAddress(registers, source), byte)
            case (PlayPlayNestedVM.v310, 0xc5): // LOAD64
                let source = try readI16()
                let immediate = try readU32()
                let registers = try registersPointer()
                let base = try memoryBase()
                let old = try read32(registers, source)
                let address = base &+ UInt64(immediate) &+ UInt64(old)
                let value = try memory.readU64(address)
                try write64(registers, source, value)
            case (PlayPlayNestedVM.v310, 0x82), (PlayPlayNestedVM.v400, 0x82): // imm16 * key + imm32
                let source = try readI16()
                let immediate16 = try readU16()
                let immediate32 = UInt32(bitPattern: try readI32())
                let registers = try registersPointer()
                let key = try key()
                let value = UInt32(immediate16) &* key &+ immediate32
                try write32(registers, source, value)
            case (PlayPlayNestedVM.v310, 0x8c), (PlayPlayNestedVM.v400, 0x8c): // NOP +2
                guard cursor + 2 <= program.count else {
                    throw PlayPlayError("nested vm truncated")
                }
                cursor += 2
            case (PlayPlayNestedVM.v310, 0xdd), (PlayPlayNestedVM.v400, 0xdd): // LOAD32
                let source = try readI16()
                let immediate = try readU32()
                let registers = try registersPointer()
                let base = try memoryBase()
                let old = try read32(registers, source)
                try write32(registers, source, 0)
                let address = base &+ UInt64(immediate) &+ UInt64(old)
                let value = try memory.readU32(address)
                try write32(registers, source, value)
            case (PlayPlayNestedVM.v310, 0x92), (PlayPlayNestedVM.v400, 0x92): // SUB32
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index) &- read32(registers, index + 1)
                try write32(registers, index, value)
            case (PlayPlayNestedVM.v310, 0x97), (PlayPlayNestedVM.v400, 0x97): // XOR32
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index) ^ read32(registers, index + 1)
                try write32(registers, index, value)
            case (PlayPlayNestedVM.v310, 0x9c), (PlayPlayNestedVM.v400, 0x9c): // ZEXT32 -> 64
                let index = try readI16()
                let registers = try registersPointer()
                let value = UInt64(try read32(registers, index))
                try write64(registers, index, value)
            case (PlayPlayNestedVM.v310, 0xa0), (PlayPlayNestedVM.v400, 0xa0): // SHL64
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index)
                let count = UInt64(try read64(registers, index + 2) & 0xff) & 0x3f
                try write64(registers, index, value &<< count)
            case (PlayPlayNestedVM.v310, 0xb8): // SHL32
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index)
                let count = UInt32(try read32(registers, index + 1) & 0xff) & 0x1f
                try write32(registers, index, value &<< count)
            case (PlayPlayNestedVM.v310, 0xbf), (PlayPlayNestedVM.v400, 0xbf), (PlayPlayNestedVM.v310, 0xff), (PlayPlayNestedVM.v400, 0xff),
                 (PlayPlayNestedVM.v720, 0x3a), (PlayPlayNestedVM.v810, 0x3a), (PlayPlayNestedVM.v720, 0xc6), (PlayPlayNestedVM.v810, 0xc6): // MOV32
                let destination = try readI16()
                let immediate = try readU32()
                let registers = try registersPointer()
                try write32(registers, destination, immediate)
            case (PlayPlayNestedVM.v310, 0xc1), (PlayPlayNestedVM.v400, 0xc1): // SHR64 logical
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index)
                let count = UInt64(try read64(registers, index + 2) & 0xff) & 0x3f
                try write64(registers, index, value &>> count)
            case (PlayPlayNestedVM.v310, 0xe1): // MUL32
                let index = try readI16()
                let registers = try registersPointer()
                let left = Int32(bitPattern: try read32(registers, index))
                let right = Int32(bitPattern: try read32(registers, index + 1))
                try write32(registers, index, UInt32(bitPattern: left &* right))
            case (PlayPlayNestedVM.v310, 0xf5), (PlayPlayNestedVM.v400, 0xf5): // MOV64
                let destination = try readI16()
                let immediate = try readU64()
                let registers = try registersPointer()
                try write64(registers, destination, immediate)
            case (PlayPlayNestedVM.v310, 0xfa), (PlayPlayNestedVM.v400, 0xfa): // SUB64
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index) &- read64(registers, index + 2)
                try write64(registers, index, value)
            case (PlayPlayNestedVM.v720, 0x18), (PlayPlayNestedVM.v810, 0x18): // SHR32 logical
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index)
                let count = UInt32(try read32(registers, index + 1) & 0xff) & 0x1f
                try write32(registers, index, value &>> count)
            case (PlayPlayNestedVM.v720, 0x48), (PlayPlayNestedVM.v810, 0x48): // MULADD32
                let destination = try readI16()
                let source = try readI16()
                let multiplier = UInt32(bitPattern: try readI32())
                let addend = UInt32(bitPattern: try readI32())
                let registers = try registersPointer()
                let value = multiplier &* (try read32(registers, source)) &+ addend
                try write32(registers, destination, value)
            case (PlayPlayNestedVM.v720, 0xae): // AND32
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read32(registers, index) & read32(registers, index + 1)
                try write32(registers, index, value)
            case (PlayPlayNestedVM.v720, 0xeb), (PlayPlayNestedVM.v810, 0xeb): // MULADD32
                let first = try readI16()
                let second = try readI16()
                let multiplier = UInt32(bitPattern: try readI32())
                let addend = UInt32(bitPattern: try readI32())
                let registers = try registersPointer()
                let value = multiplier &* (try read32(registers, first)) &+ addend
                try write32(registers, second, value)
            case (PlayPlayNestedVM.v400, 0xd4): // XOR64
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index) ^ read64(registers, index + 2)
                try write64(registers, index, value)
            case (PlayPlayNestedVM.v400, 0xd9): // ROL64
                let index = try readI16()
                let registers = try registersPointer()
                let value = try read64(registers, index)
                let count = UInt64(try read64(registers, index + 2) & 0xff) & 0x3f
                try write64(registers, index, PlayPlayNestedVM.rotateLeft64(value, count))
            default:
                throw PlayPlayError(
                    "unknown nested opcode \(String(opcode, radix: 16)) in VM \(String(variant, radix: 16)) at cursor \(max(cursor - 1, 0))"
                )
            }
        }
    }

    static func run(variant: UInt64, encoded: [UInt8], state: UInt64, memory: PlayPlayMemory) throws {
        guard variant == v310 || variant == v400 || variant == v720 || variant == v810 else {
            throw PlayPlayError("unknown nested VM \(String(variant, radix: 16))")
        }
        let key = try memory.readU32(state + 0x10)
        let program = decode(variant: variant, source: encoded, key: key)
        let context = Context(program: program, memory: memory, state: state)
        while context.cursor < program.count {
            let opcode = program[context.cursor]
            context.cursor += 1
            try context.step(variant: variant, opcode: opcode)
        }
    }
}
