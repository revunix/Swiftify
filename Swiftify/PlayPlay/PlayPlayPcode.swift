import Foundation

/// Nested constants at the top of the PlayPlay P-code runtime.
nonisolated enum PlayPlayPcodeAddresses {
    static let imageHeap: UInt64 = 0x4000_0000
    static let heapSize: UInt64 = 0x0100_0000
    static let stack: UInt64 = 0x8000_0000
    static let stub: UInt64 = 0x5000_0000
    static let stop: UInt64 = 0x5010_0000
    static let handler: UInt64 = 0x1626_2c0
    static let result: UInt64 = 0x1627_05a
    static let cipherInit: UInt64 = 0x251b_de0
    static let seekCipher: UInt64 = 0x251b_e40
    static let transformCipher: UInt64 = 0x251c_040
    static let instructionLimit: UInt64 = 200_000_000

    static let entropy: [UInt8] = [
        0xb5, 0x6b, 0x01, 0xb4, 0xc0, 0x6c, 0x97, 0xbc, 0x6c, 0xc0, 0x31, 0x82,
        0x72, 0xd3, 0xdc, 0x16, 0x5a, 0xde, 0x5b, 0xad, 0x93, 0x8c, 0x19, 0x68,
    ]
}

/// Clean-room P-code runtime for PlayPlay license key derivation and cipher setup.
nonisolated final class PlayPlayPcodeRuntime {
    static let spaceNone: UInt8 = 0
    static let spaceConstant: UInt8 = 1
    static let spaceRam: UInt8 = 2
    static let spaceReg: UInt8 = 3
    static let spaceUnique: UInt8 = 4

    private let base: UInt64
    private let fsbase: UInt64
    private var heap: UInt64
    private(set) var cipher: UInt64 = 0
    private var pc: UInt64 = 0
    private var entropyOffset: Int = 0
    private var registers: [UInt8]
    private var temporaries: [UInt8]
    private let memory: PlayPlayMemory
    private let imports: [(address: UInt64, name: String)]
    private let program: PlayPlayProgram

    init(program: PlayPlayProgram, memoryData: Data, importsText: String) throws {
        let raw = try PlayPlayGzip.shared.decompress(memoryData)
        guard raw.count >= 34, Array(raw[0..<6]) == Array("SPMEM1".utf8) else {
            throw PlayPlayError("invalid memory image")
        }
        let base = Self.readU64(raw, 6)
        let fsbase = Self.readU64(raw, 14)
        let heap = Self.readU64(raw, 22)
        guard heap >= PlayPlayPcodeAddresses.imageHeap,
              heap <= PlayPlayPcodeAddresses.imageHeap + PlayPlayPcodeAddresses.heapSize else {
            throw PlayPlayError("invalid heap in memory image")
        }
        let memory = try PlayPlayMemory(image: raw)
        self.base = base
        self.fsbase = fsbase
        self.heap = heap
        self.memory = memory
        self.imports = Self.parseImports(importsText)
        self.program = program
        self.registers = [UInt8](repeating: 0, count: 0x1400)
        self.temporaries = [UInt8](repeating: 0, count: 0x34c000)
    }

    private static func readU64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(bytes[offset + i]) << (UInt64(i) * 8)
        }
        return value
    }

    private static func parseImports(_ text: String) -> [(address: UInt64, name: String)] {
        var out: [(address: UInt64, name: String)] = []
        out.reserveCapacity(600)
        for rawLine in text.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            while line.hasSuffix(",") {
                line.removeLast()
            }
            guard line.hasPrefix("{"), line.hasSuffix("}") else { continue }
            let inner = String(line.dropFirst().dropLast())
            guard let comma = inner.firstIndex(of: ",") else { continue }
            var addressText = String(inner[..<comma]).trimmingCharacters(in: .whitespaces)
            if addressText.hasSuffix("ULL") {
                addressText.removeLast(3)
            }
            while addressText.hasPrefix("0x") {
                addressText.removeFirst(2)
            }
            guard let address = UInt64(addressText, radix: 16) else { continue }
            var name = String(inner[inner.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
            while name.hasPrefix("\"") { name.removeFirst() }
            while name.hasSuffix("\"") { name.removeLast() }
            out.append((address, name))
        }
        out.sort { $0.address < $1.address }
        return out
    }

    private func register64(_ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(registers[offset + i]) << (UInt64(i) * 8)
        }
        return value
    }

    private func setRegister64(_ offset: Int, _ value: UInt64) {
        for i in 0..<8 {
            registers[offset + i] = UInt8(truncatingIfNeeded: value >> UInt64(i * 8))
        }
    }

    private func external(_ address: UInt64) -> String? {
        var low = 0
        var high = imports.count
        while low < high {
            let mid = (low + high) >> 1
            if imports[mid].address < address {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low < imports.count, imports[low].address == address {
            return imports[low].name
        }
        return nil
    }

    private func allocate(_ size: UInt64) throws -> UInt64 {
        heap = (heap &+ 15) & ~UInt64(15)
        let result = heap
        let increment: UInt64 = size == 0 ? 1 : size
        let (next, overflow) = heap.addingReportingOverflow(increment)
        guard !overflow else {
            throw PlayPlayError("heap overflow")
        }
        heap = next
        guard heap <= PlayPlayPcodeAddresses.imageHeap + PlayPlayPcodeAddresses.heapSize else {
            throw PlayPlayError("heap exhausted")
        }
        return result
    }

    private func prepareThread() throws {
        setRegister64(0x110, fsbase)
        try memory.writeU64(fsbase, fsbase)
        try memory.writeU64(fsbase + 0x28, 0x3736_3534_3332_3130)
        registers[0x1090] = 0x80
        registers[0x1091] = 0x1f
        registers[0x1092] = 0
        registers[0x1093] = 0
    }

    private func returnExternal(_ value: UInt64) throws {
        let stack = register64(0x20)
        let destination = try memory.readU64(stack)
        setRegister64(0, value)
        setRegister64(0x20, stack &+ 8)
        pc = destination
    }

    private func runExternal() throws {
        let name = external(pc) ?? {
            // Report the failing address in the caller.
            ""
        }()
        guard !name.isEmpty else {
            throw PlayPlayError("unknown external call at \(String(pc, radix: 16))")
        }
        let first = register64(0x38)
        let second = register64(0x30)
        let third = register64(0x10)
        switch name {
        case "memcpy", "memmove":
            let length = Int(third)
            var data = [UInt8](repeating: 0, count: length)
            try memory.read(second, &data)
            try memory.write(first, data)
            try returnExternal(first)
        case "memset":
            let length = Int(third)
            let data = [UInt8](repeating: UInt8(truncatingIfNeeded: second), count: length)
            try memory.write(first, data)
            try returnExternal(first)
        case "malloc", "realloc":
            let pointer = try allocate(first)
            try returnExternal(pointer)
        case "strlen", "strnlen":
            var length: UInt64 = 0
            while true {
                let byte = try memory.readU8(first &+ length)
                length = length &+ 1
                if byte == 0 { break }
            }
            try returnExternal(length &- 1)
        case "read":
            let length = Int(third)
            var data = [UInt8](repeating: 0, count: length)
            let source = PlayPlayPcodeAddresses.entropy
            for i in 0..<length {
                data[i] = source[(entropyOffset + i) % source.count]
            }
            entropyOffset = (entropyOffset + length) % source.count
            try memory.write(second, data)
            try returnExternal(third)
        case "__errno_location":
            try returnExternal(fsbase + 0x800)
        case "strerror_r":
            try returnExternal(second)
        case "fwrite":
            try returnExternal(third)
        case "__stack_chk_fail", "__assert_fail", "abort":
            throw PlayPlayError("fatal external call: \(name)")
        case "open":
            try returnExternal(3)
        case "aligned_alloc":
            let pointer = try allocate(second)
            try returnExternal(pointer)
        case "calloc":
            let pointer = try allocate(first &* second)
            try returnExternal(pointer)
        default:
            try returnExternal(0)
        }
    }

    private func runNested() throws -> Bool {
        let variant = pc &- base
        guard variant == PlayPlayNestedVM.v310 || variant == PlayPlayNestedVM.v400
            || variant == PlayPlayNestedVM.v720 || variant == PlayPlayNestedVM.v810 else {
            return false
        }
        let source = register64(0x38)
        let length = Int(register64(0x30))
        let state = register64(0x10)
        guard length <= 1_000_000 else {
            throw PlayPlayError("nested program too large")
        }
        var encoded = [UInt8](repeating: 0, count: length)
        try memory.read(source, &encoded)
        try PlayPlayNestedVM.run(variant: variant, encoded: encoded, state: state, memory: memory)
        let stack = register64(0x20)
        let destination = try memory.readU64(stack)
        setRegister64(0x20, stack &+ 8)
        pc = destination
        return true
    }

    @inline(__always)
    static func mask(_ size: UInt8) -> UInt128 {
        if size >= 16 { return UInt128.max }
        if size == 0 { return 0 }
        return (UInt128(1) << (UInt32(size) * 8)) - 1
    }

    @inline(__always)
    static func signedValue(_ value: UInt128, _ size: UInt8) -> Int128 {
        var v = value
        if size < 16 && size > 0 {
            let signBit = UInt128(1) << (UInt32(size) * 8 - 1)
            if (v & signBit) != 0 {
                v |= ~mask(size)
            }
        }
        return Int128(bitPattern: v)
    }

    @inline(__always)
    static func low(_ value: UInt128) -> UInt64 {
        UInt64(truncatingIfNeeded: value)
    }

    @inline(__always)
    static func asFloat64(_ value: UInt128, _ size: UInt8) -> Double {
        if size == 8 {
            return Double(bitPattern: low(value))
        }
        return Double(Float(bitPattern: UInt32(truncatingIfNeeded: low(value))))
    }

    @inline(__always)
    static func floatBits(_ value: Double, _ size: UInt8) -> UInt128 {
        if size == 8 {
            return UInt128(value.bitPattern)
        }
        return UInt128(UInt64(Float(value).bitPattern))
    }

    @inline(__always)
    static func rustFloatToInt64(_ value: Double) -> Int64 {
        if value.isNaN { return 0 }
        if value >= 9_223_372_036_854_775_808.0 { return Int64.max }
        if value <= -9_223_372_036_854_775_808.0 { return Int64.min }
        return Int64(value)
    }

    private func readVector(_ array: [UInt8], offset: Int, size: Int) -> UInt128 {
        if size == 0 { return 0 }
        if size <= 8 {
            var value: UInt64 = 0
            for i in 0..<size {
                value |= UInt64(array[offset + i]) << (UInt64(i) * 8)
            }
            return UInt128(value)
        }
        var low: UInt64 = 0
        var high: UInt64 = 0
        for i in 0..<8 {
            low |= UInt64(array[offset + i]) << (UInt64(i) * 8)
            high |= UInt64(array[offset + 8 + i]) << (UInt64(i) * 8)
        }
        return UInt128(low) | UInt128(high) << 64
    }

    private func writeVector(_ array: inout [UInt8], offset: Int, size: Int, value: UInt128) {
        if size == 0 { return }
        if size <= 8 {
            let low = UInt64(truncatingIfNeeded: value)
            for i in 0..<size {
                array[offset + i] = UInt8(truncatingIfNeeded: low >> UInt64(i * 8))
            }
            return
        }
        let low = UInt64(truncatingIfNeeded: value)
        let high = UInt64(truncatingIfNeeded: value >> 64)
        for i in 0..<8 {
            array[offset + i] = UInt8(truncatingIfNeeded: low >> UInt64(i * 8))
            array[offset + 8 + i] = UInt8(truncatingIfNeeded: high >> UInt64(i * 8))
        }
    }

    private func get(_ node: PlayPlayVarnode) throws -> UInt128 {
        let value: UInt128
        switch node.space {
        case Self.spaceNone:
            value = 0
        case Self.spaceConstant:
            value = UInt128(node.offset)
        case Self.spaceRam:
            let size = Int(node.size)
            if size == 0 {
                value = 0
            } else if size <= 8 {
                value = UInt128(try memory.readPartial(node.offset, count: size))
            } else {
                let (low, high) = try memory.read16(node.offset)
                value = UInt128(low) | UInt128(high) << 64
            }
        case Self.spaceReg:
            let offset = Int(node.offset)
            let size = Int(node.size)
            if size == 0 {
                value = 0
            } else {
                guard offset + size <= registers.count else {
                    throw PlayPlayError("register outside state")
                }
                value = readVector(registers, offset: offset, size: size)
            }
        case Self.spaceUnique:
            let offset = Int(node.offset)
            let size = Int(node.size)
            if size == 0 {
                value = 0
            } else {
                guard offset + size <= temporaries.count else {
                    throw PlayPlayError("temporary value outside state")
                }
                value = readVector(temporaries, offset: offset, size: size)
            }
        default:
            throw PlayPlayError("invalid varnode space")
        }
        return value & Self.mask(node.size)
    }

    private func put(_ node: PlayPlayVarnode, _ rawValue: UInt128) throws {
        let value = rawValue & Self.mask(node.size)
        switch node.space {
        case Self.spaceNone:
            return
        case Self.spaceConstant:
            throw PlayPlayError("write to constant")
        case Self.spaceRam:
            let size = Int(node.size)
            if size == 0 { return }
            if size <= 8 {
                try memory.writePartial(node.offset, value: UInt64(truncatingIfNeeded: value), count: size)
            } else {
                let low = UInt64(truncatingIfNeeded: value)
                let high = UInt64(truncatingIfNeeded: value >> 64)
                try memory.write16(node.offset, low: low, high: high)
            }
        case Self.spaceReg:
            let offset = Int(node.offset)
            let size = Int(node.size)
            if size > 0 {
                guard offset + size <= registers.count else {
                    throw PlayPlayError("register outside state")
                }
                writeVector(&registers, offset: offset, size: size, value: value)
            }
        case Self.spaceUnique:
            let offset = Int(node.offset)
            let size = Int(node.size)
            if size > 0 {
                guard offset + size <= temporaries.count else {
                    throw PlayPlayError("temporary value outside state")
                }
                writeVector(&temporaries, offset: offset, size: size, value: value)
            }
        default:
            throw PlayPlayError("invalid varnode space")
        }
    }

    private func execute(_ program: PlayPlayProgram, _ instruction: PlayPlayInstruction) throws {
        var next = pc &+ UInt64(instruction.size)
        let opsStart = Int(instruction.opsStart)
        let opsCount = Int(instruction.opsCount)
        var index = 0
        while index < opsCount {
            let op = program.operation(opsStart + index)
            let directControl = (op.opcode == 3 || op.opcode == 4 || op.opcode == 6) && op.input0.space == Self.spaceRam
            let a: UInt128
            if directControl {
                a = UInt128(op.input0.offset)
            } else {
                a = try get(op.input0)
            }
            let b = try get(op.input1)
            var result: UInt128 = 0
            let size = op.output.size
            var nextIndex = index + 1
            switch op.opcode {
            case 0:
                result = a
            case 1:
                let readSize = Int(size)
                if readSize == 0 {
                    result = 0
                } else if readSize <= 8 {
                    result = UInt128(try memory.readPartial(Self.low(b), count: readSize))
                } else {
                    let (low, high) = try memory.read16(Self.low(b))
                    result = UInt128(low) | UInt128(high) << 64
                }
            case 2:
                let value = try get(op.input2)
                let writeSize = Int(op.input2.size)
                if writeSize > 0 {
                    if writeSize <= 8 {
                        try memory.writePartial(Self.low(b), value: UInt64(truncatingIfNeeded: value), count: writeSize)
                    } else {
                        let low = UInt64(truncatingIfNeeded: value)
                        let high = UInt64(truncatingIfNeeded: value >> 64)
                        try memory.write16(Self.low(b), low: low, high: high)
                    }
                }
            case 3, 4:
                let take = op.opcode == 3 || b != 0
                if take {
                    if op.input0.space == Self.spaceConstant {
                        let offset = Int64(bitPattern: op.input0.offset)
                        let target = Int64(index) &+ offset
                        nextIndex = Int(max(target, 0))
                    } else {
                        next = Self.low(a)
                        nextIndex = opsCount
                    }
                }
            case 5:
                if op.input0.space == Self.spaceConstant {
                    let offset = Int64(bitPattern: op.input0.offset)
                    let target = Int64(index) &+ offset
                    nextIndex = Int(max(target, 0))
                } else {
                    next = Self.low(a)
                    nextIndex = opsCount
                }
            case 6, 7:
                next = Self.low(a)
                nextIndex = opsCount
            case 8:
                next = Self.low(a)
                nextIndex = opsCount
            case 9:
                result = a == b ? 1 : 0
            case 10:
                result = a != b ? 1 : 0
            case 11:
                result = a < b ? 1 : 0
            case 12:
                result = Self.signedValue(a, op.input0.size) < Self.signedValue(b, op.input1.size) ? 1 : 0
            case 13:
                result = a &+ b
            case 14:
                result = a &- b
            case 15:
                result = a &* b
            case 16:
                guard b != 0 else { throw PlayPlayError("division by zero") }
                result = a / b
            case 17:
                let left = Self.signedValue(a, op.input0.size)
                let right = Self.signedValue(b, op.input1.size)
                guard right != 0 else { throw PlayPlayError("Vorzeichen-division by zero") }
                if left == Int128.min && right == -1 {
                    result = UInt128(bitPattern: left)
                } else {
                    result = UInt128(bitPattern: left / right)
                }
            case 18:
                guard b != 0 else { throw PlayPlayError("remainder division by zero") }
                result = a % b
            case 19:
                let left = Self.signedValue(a, op.input0.size)
                let right = Self.signedValue(b, op.input1.size)
                guard right != 0 else { throw PlayPlayError("Vorzeichen-remainder division by zero") }
                if left == Int128.min && right == -1 {
                    result = 0
                } else {
                    result = UInt128(bitPattern: left % right)
                }
            case 20:
                result = a & b
            case 21:
                result = a | b
            case 22:
                result = a ^ b
            case 23:
                if b >= UInt128(op.input0.size) * 8 {
                    result = 0
                } else {
                    result = a &<< Int(Self.low(b))
                }
            case 24:
                if b >= UInt128(op.input0.size) * 8 {
                    result = 0
                } else {
                    result = a &>> Int(Self.low(b))
                }
            case 25:
                if b >= UInt128(op.input0.size) * 8 {
                    result = Self.signedValue(a, op.input0.size) < 0 ? Self.mask(size) : 0
                } else {
                    result = UInt128(bitPattern: Self.signedValue(a, op.input0.size) >> Int(Self.low(b)))
                }
            case 26:
                result = a > (Self.mask(op.input0.size) &- b) ? 1 : 0
            case 27:
                let inputSize = op.input0.size
                let value = (a &+ b) & Self.mask(inputSize)
                if inputSize == 0 {
                    result = 0
                } else {
                    let sign = UInt128(1) << (UInt32(inputSize) * 8 - 1)
                    result = ((a ^ value) & (b ^ value) & sign) != 0 ? 1 : 0
                }
            case 28:
                let inputSize = op.input0.size
                let value = (a &- b) & Self.mask(inputSize)
                if inputSize == 0 {
                    result = 0
                } else {
                    let sign = UInt128(1) << (UInt32(inputSize) * 8 - 1)
                    result = ((a ^ b) & (a ^ value) & sign) != 0 ? 1 : 0
                }
            case 29:
                result = a
            case 30:
                result = UInt128(bitPattern: Self.signedValue(a, op.input0.size))
            case 31:
                result = ~a
            case 32:
                result = 0 &- a
            case 33:
                result = a == 0 ? 1 : 0
            case 34:
                result = (a != 0 && b != 0) ? 1 : 0
            case 35:
                result = (a != 0 || b != 0) ? 1 : 0
            case 36:
                result = ((a != 0) != (b != 0)) ? 1 : 0
            case 37:
                let high = UInt64(truncatingIfNeeded: a >> 64)
                let low = Self.low(a)
                result = UInt128(high.nonzeroBitCount + low.nonzeroBitCount)
            case 38:
                let shift = Self.low(b) &* 8
                result = a &>> Int(shift & 127)
            case 39:
                guard op.input0.size == 8, op.input1.size == 8, size == 8 else {
                    throw PlayPlayError("unsupported floating-point width")
                }
                let x = Double(bitPattern: Self.low(a))
                let y = Double(bitPattern: Self.low(b))
                result = UInt128((x * y).bitPattern)
            case 40:
                guard op.input0.size == 8, size == 8 else {
                    throw PlayPlayError("unsupported floating-point conversion")
                }
                let value = Double(bitPattern: Self.low(a))
                result = UInt128(UInt64(bitPattern: Self.rustFloatToInt64(value)))
            case 41:
                guard Self.low(a) == 0x11 || Self.low(a) == 0x12 else {
                    throw PlayPlayError("unsupported processor operation \(String(Self.low(a), radix: 16)) at \(String(pc, radix: 16))")
                }
            case 42:
                result = Self.floatBits(Double(Self.signedValue(a, op.input0.size)), size)
            case 43:
                result = Self.floatBits(
                    Self.asFloat64(a, op.input0.size) / Self.asFloat64(b, op.input1.size),
                    size
                )
            case 44:
                result = Self.asFloat64(a, op.input0.size) == Self.asFloat64(b, op.input1.size) ? 1 : 0
            case 45:
                result = Self.asFloat64(a, op.input0.size) < Self.asFloat64(b, op.input1.size) ? 1 : 0
            case 46:
                result = Self.asFloat64(a, op.input0.size).isNaN ? 1 : 0
            default:
                throw PlayPlayError("unexpected opcode \(op.opcode)")
            }
            if !(op.opcode == 2 || (op.opcode >= 3 && op.opcode <= 8)) && op.output.space != Self.spaceNone {
                try put(op.output, result)
            }
            index = nextIndex
        }
        pc = next
    }

    private func run(_ start: UInt64, wantResult: Bool) throws -> [UInt8]? {
        pc = start
        let program = self.program
        for _ in 0..<PlayPlayPcodeAddresses.instructionLimit {
            if pc == PlayPlayPcodeAddresses.stop {
                return nil
            }
            if wantResult && pc == base + PlayPlayPcodeAddresses.result {
                let stack = register64(0x20)
                var result = [UInt8](repeating: 0, count: 28)
                try memory.read(stack + 0x10d0, &result)
                return result
            }
            if pc >= PlayPlayPcodeAddresses.stub && pc < PlayPlayPcodeAddresses.stop {
                try runExternal()
                continue
            }
            if try runNested() {
                continue
            }
            guard let index = program.find(pc) else {
                throw PlayPlayError("missing instruction at \(String(pc, radix: 16)) (RVA \(String(pc &- base, radix: 16)))")
            }
            try execute(program, program.instructions[index])
        }
        throw PlayPlayError("instruction limit reached")
    }

    func derive(response: [UInt8]) throws -> [UInt8] {
        guard response.count == 24 else {
            throw PlayPlayError("expected a 24-byte PlayPlay response")
        }
        let input = try allocate(24)
        let string = try allocate(24)
        let first = try allocate(4096)
        let second = try allocate(4096)
        try memory.write(input, response)
        try memory.writeU64(string, 33)
        try memory.writeU64(string + 8, 24)
        try memory.writeU64(string + 16, input)
        try memory.writeU32(second + 0x68, 1)
        let stack = PlayPlayPcodeAddresses.stack + 0x1f0000
        try memory.writeU64(stack, PlayPlayPcodeAddresses.stop)
        setRegister64(0x20, stack)
        setRegister64(0x38, first)
        setRegister64(0x30, second)
        setRegister64(0x10, string)
        try prepareThread()
        entropyOffset = 0
        guard let result = try run(base + PlayPlayPcodeAddresses.handler, wantResult: true) else {
            throw PlayPlayError("PlayPlay derive returned no result")
        }
        return result
    }

    func initCipher(key: [UInt8]) throws {
        guard key.count == 28 else {
            throw PlayPlayError("expected a 28-byte PlayPlay key")
        }
        let context = try allocate(0x400)
        let input = try allocate(28)
        try memory.write(input, key)
        let stack = PlayPlayPcodeAddresses.stack + 0x1e0000
        try memory.writeU64(stack, PlayPlayPcodeAddresses.stop)
        setRegister64(0x20, stack)
        setRegister64(0x38, context)
        setRegister64(0x30, input)
        try prepareThread()
        _ = try run(base + PlayPlayPcodeAddresses.cipherInit, wantResult: false)
        cipher = context
    }

    func cipherState() throws -> [UInt8] {
        guard cipher != 0 else {
            throw PlayPlayError("cipher is not initialized")
        }
        var state = [UInt8](repeating: 0, count: 0x310)
        try memory.read(cipher, &state)
        return state
    }

    func setCipherState(_ state: [UInt8]) throws {
        if cipher == 0 {
            cipher = try allocate(0x400)
        }
        try memory.write(cipher, state)
    }

    func seekCipher(block: UInt64) throws {
        guard cipher != 0 else {
            throw PlayPlayError("cipher is not initialized")
        }
        let stack = PlayPlayPcodeAddresses.stack + 0x1e0000
        try memory.writeU64(stack, PlayPlayPcodeAddresses.stop)
        setRegister64(0x20, stack)
        setRegister64(0x38, cipher)
        setRegister64(0x30, block &<< 4)
        setRegister64(0x10, 0)
        setRegister64(0x8, 0)
        setRegister64(0x80, 0)
        try prepareThread()
        _ = try run(base + PlayPlayPcodeAddresses.seekCipher, wantResult: false)
    }

    func transformCipher() throws {
        guard cipher != 0 else {
            throw PlayPlayError("cipher is not initialized")
        }
        let stack = PlayPlayPcodeAddresses.stack + 0x1e0000
        try memory.writeU64(stack, PlayPlayPcodeAddresses.stop)
        setRegister64(0x20, stack)
        setRegister64(0x38, cipher + 0xc)
        setRegister64(0x30, cipher + 0x2f4)
        try prepareThread()
        _ = try run(base + PlayPlayPcodeAddresses.transformCipher, wantResult: false)
    }
}


