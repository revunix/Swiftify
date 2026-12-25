import Foundation

/// The decompressed initial memory image, kept in its page-record layout.
///
/// Each memory page in the image is preceded by its 12-byte address/length
/// record. Page data stays in that buffer instead of being copied into
/// separate segment vectors.
nonisolated final class PlayPlayMemory {
    static let page = 4096
    static let pageRecord = page + 12
    static let imageHeap: UInt64 = 0x4000_0000
    static let heapSize: UInt64 = 0x0100_0000

    struct Segment {
        let start: UInt64
        let offset: Int
        let pages: Int
    }

    private var data: [UInt8]
    private let segments: [Segment]

    init(image: [UInt8]) throws {
        guard image.count >= 34, Array(image[0..<6]) == Array("SPMEM1".utf8) else {
            throw PlayPlayError("invalid memory image")
        }
        let count = Int(Self.readU32(image, 30))
        var pos = 34
        var pages: [(address: UInt64, offset: Int)] = []
        pages.reserveCapacity(count)
        for i in 0..<count {
            guard pos + 12 <= image.count else {
                throw PlayPlayError("truncated memory image page \(i)")
            }
            let address = Self.readU64(image, pos)
            let length = Int(Self.readU32(image, pos + 8))
            pos += 12
            guard length == Self.page else {
                throw PlayPlayError("invalid memory page length \(length)")
            }
            let end = pos + length
            guard end <= image.count else {
                throw PlayPlayError("truncated memory image")
            }
            pages.append((address, pos))
            pos = end
        }
        guard pos == image.count else {
            throw PlayPlayError("unexpected bytes in memory image")
        }
        pages.sort { $0.address < $1.address }
        var segments: [Segment] = []
        segments.reserveCapacity(pages.count)
        var start = 0
        while start < pages.count {
            let first = pages[start]
            var end = start + 1
            while end < pages.count,
                  pages[end].address == pages[end - 1].address &+ UInt64(Self.page),
                  pages[end].offset == pages[end - 1].offset + Self.pageRecord {
                end += 1
            }
            segments.append(Segment(start: first.address, offset: first.offset, pages: end - start))
            start = end
        }
        self.data = image
        self.segments = segments
    }

    @inline(__always)
    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    @inline(__always)
    private static func readU64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        UInt64(readU32(bytes, offset)) | UInt64(readU32(bytes, offset + 4)) << 32
    }

    @inline(__always)
    private func find(_ address: UInt64, _ size: UInt64) throws -> Int {
        let end = address.addingReportingOverflow(size)
        guard !end.overflow else {
            throw PlayPlayError("address overflow")
        }
        var low = 0
        var high = segments.count
        while low < high {
            let mid = (low + high) >> 1
            if segments[mid].start <= address {
                low = mid + 1
            } else {
                high = mid
            }
        }
        guard low > 0 else {
            throw PlayPlayError("invalid memory access at \(address) (\(size) bytes)")
        }
        let i = low - 1
        let segment = segments[i]
        if end.partialValue > segment.start + UInt64(segment.pages) * UInt64(Self.page) {
            throw PlayPlayError("invalid memory access at \(address) (\(size) bytes)")
        }
        return i
    }

    func read(_ address: UInt64, into out: UnsafeMutablePointer<UInt8>, count: Int) throws {
        if count == 0 { return }
        let segment = segments[try find(address, UInt64(count))]
        var offset = Int(address - segment.start)
        var done = 0
        var source = segment.offset + (offset / Self.page) * Self.pageRecord + (offset % Self.page)
        while done < count {
            let within = offset % Self.page
            let chunk = min(Self.page - within, count - done)
            data.withUnsafeBufferPointer { buffer in
                out.advanced(by: done).update(from: buffer.baseAddress! + source, count: chunk)
            }
            done += chunk
            offset += chunk
            source += chunk
            if done < count {
                source += 12
            }
        }
    }

    func write(_ address: UInt64, from input: UnsafePointer<UInt8>, count: Int) throws {
        if count == 0 { return }
        let segment = segments[try find(address, UInt64(count))]
        var offset = Int(address - segment.start)
        var done = 0
        var target = segment.offset + (offset / Self.page) * Self.pageRecord + (offset % Self.page)
        while done < count {
            let within = offset % Self.page
            let chunk = min(Self.page - within, count - done)
            data.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress!.advanced(by: target).update(from: input.advanced(by: done), count: chunk)
            }
            done += chunk
            offset += chunk
            target += chunk
            if done < count {
                target += 12
            }
        }
    }

    func read(_ address: UInt64, _ out: inout [UInt8]) throws {
        if out.isEmpty { return }
        let segment = segments[try find(address, UInt64(out.count))]
        var offset = Int(address - segment.start)
        var done = 0
        while done < out.count {
            let within = offset % Self.page
            let chunk = min(Self.page - within, out.count - done)
            let source = segment.offset + (offset / Self.page) * Self.pageRecord + within
            for i in 0..<chunk {
                out[done + i] = data[source + i]
            }
            done += chunk
            offset += chunk
        }
    }

    func write(_ address: UInt64, _ bytes: [UInt8]) throws {
        if bytes.isEmpty { return }
        let segment = segments[try find(address, UInt64(bytes.count))]
        var offset = Int(address - segment.start)
        var done = 0
        while done < bytes.count {
            let within = offset % Self.page
            let chunk = min(Self.page - within, bytes.count - done)
            let target = segment.offset + (offset / Self.page) * Self.pageRecord + within
            for i in 0..<chunk {
                data[target + i] = bytes[done + i]
            }
            done += chunk
            offset += chunk
        }
    }

    @inline(__always)
    func readU8(_ address: UInt64) throws -> UInt8 {
        let segment = segments[try find(address, 1)]
        let offset = Int(address - segment.start)
        let index = segment.offset + (offset / Self.page) * Self.pageRecord + (offset % Self.page)
        return data[index]
    }

    @inline(__always)
    func writeU8(_ address: UInt64, _ value: UInt8) throws {
        let segment = segments[try find(address, 1)]
        let offset = Int(address - segment.start)
        let index = segment.offset + (offset / Self.page) * Self.pageRecord + (offset % Self.page)
        data[index] = value
    }

    @inline(__always)
    func readU32(_ address: UInt64) throws -> UInt32 {
        var value: UInt32 = 0
        try withUnsafeMutableBytes(of: &value) { raw in
            try read(address, into: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: 4)
        }
        return UInt32(littleEndian: value)
    }

    @inline(__always)
    func writeU32(_ address: UInt64, _ value: UInt32) throws {
        var little = value.littleEndian
        try withUnsafeBytes(of: &little) { raw in
            try write(address, from: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: 4)
        }
    }

    @inline(__always)
    func readU64(_ address: UInt64) throws -> UInt64 {
        var value: UInt64 = 0
        try withUnsafeMutableBytes(of: &value) { raw in
            try read(address, into: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: 8)
        }
        return UInt64(littleEndian: value)
    }

    @inline(__always)
    func writeU64(_ address: UInt64, _ value: UInt64) throws {
        var little = value.littleEndian
        try withUnsafeBytes(of: &little) { raw in
            try write(address, from: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: 8)
        }
    }

    /// Reads up to 8 bytes as a little-endian integer.
    @inline(__always)
    func readPartial(_ address: UInt64, count: Int) throws -> UInt64 {
        if count == 0 { return 0 }
        if count == 8 { return try readU64(address) }
        var value: UInt64 = 0
        try withUnsafeMutableBytes(of: &value) { raw in
            try read(address, into: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: count)
        }
        return value & ((UInt64(1) << (UInt64(count) * 8)) &- 1)
    }

    @inline(__always)
    func writePartial(_ address: UInt64, value: UInt64, count: Int) throws {
        if count == 0 { return }
        if count == 8 {
            try writeU64(address, value)
            return
        }
        var little = value.littleEndian
        try withUnsafeBytes(of: &little) { raw in
            try write(address, from: raw.baseAddress!.assumingMemoryBound(to: UInt8.self), count: count)
        }
    }

    func read16(_ address: UInt64) throws -> (low: UInt64, high: UInt64) {
        let low = try readU64(address)
        let high = try readU64(address + 8)
        return (low, high)
    }

    func write16(_ address: UInt64, low: UInt64, high: UInt64) throws {
        try writeU64(address, low)
        try writeU64(address + 8, high)
    }
}
