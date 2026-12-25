import Foundation
import Darwin

/// Gzip inflation through the system zlib, without an external package.
///
/// The app links no third-party libraries, so libz is resolved at runtime from
/// the system shared cache. A raw `z_stream` is laid out by hand because Swift
/// structs are not guaranteed to match C layout.
nonisolated final class PlayPlayGzip: @unchecked Sendable {
    static let shared = PlayPlayGzip()

    private typealias InflateInit2 = @convention(c) (UnsafeMutableRawPointer, Int32, UnsafePointer<CChar>, Int32) -> Int32
    private typealias Inflate = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias InflateEnd = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias ZlibVersion = @convention(c) () -> UnsafePointer<CChar>

    private let handle: UnsafeMutableRawPointer
    private let inflateInit2: InflateInit2
    private let inflate: Inflate
    private let inflateEnd: InflateEnd
    private let version: UnsafePointer<CChar>

    private init() {
        guard let handle = dlopen("/usr/lib/libz.1.dylib", RTLD_NOW) else {
            fatalError("PlayPlay: cannot load system zlib")
        }
        self.handle = handle
        guard let initSymbol = dlsym(handle, "inflateInit2_"),
              let inflateSymbol = dlsym(handle, "inflate"),
              let endSymbol = dlsym(handle, "inflateEnd"),
              let versionSymbol = dlsym(handle, "zlibVersion") else {
            fatalError("PlayPlay: system zlib is missing inflate symbols")
        }
        self.inflateInit2 = unsafeBitCast(initSymbol, to: InflateInit2.self)
        self.inflate = unsafeBitCast(inflateSymbol, to: Inflate.self)
        self.inflateEnd = unsafeBitCast(endSymbol, to: InflateEnd.self)
        let versionFunction = unsafeBitCast(versionSymbol, to: ZlibVersion.self)
        self.version = versionFunction()
    }

    /// Inflates a gzip (or zlib) stream, matching the Rust `GzDecoder` read.
    func decompress(_ data: Data) throws -> [UInt8] {
        guard !data.isEmpty else {
            throw PlayPlayError("gzip: empty input")
        }
        let expected: Int
        if data.count >= 4 {
            let tail = [UInt8](data[(data.count - 4)..<data.count])
            expected = Int(UInt32(tail[0]) | UInt32(tail[1]) << 8 | UInt32(tail[2]) << 16 | UInt32(tail[3]) << 24)
        } else {
            expected = 0
        }
        var capacity = max(expected, 1024)
        var output = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 1)
        var produced = 0
        let stream = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 8)
        memset(stream, 0, 128)
        defer {
            _ = inflateEnd(stream)
            stream.deallocate()
            output.deallocate()
        }

        var error: String?
        data.withUnsafeBytes { rawInput in
            guard let inputBase = rawInput.bindMemory(to: UInt8.self).baseAddress else {
                error = "gzip: empty input"
                return
            }
            stream.storeBytes(of: UInt64(UInt(bitPattern: inputBase)), toByteOffset: 0, as: UInt64.self)
            stream.storeBytes(of: UInt32(data.count), toByteOffset: 8, as: UInt32.self)
            stream.storeBytes(of: UInt64(UInt(bitPattern: output)), toByteOffset: 24, as: UInt64.self)
            stream.storeBytes(of: UInt32(capacity), toByteOffset: 32, as: UInt32.self)

            let initialized = inflateInit2(stream, 47, version, 112)
            guard initialized == 0 else {
                error = "gzip: zlib init failed (\(initialized))"
                return
            }
            while true {
                let availableOut = stream.load(fromByteOffset: 32, as: UInt32.self)
                let result = inflate(stream, 0)
                let remainingOut = stream.load(fromByteOffset: 32, as: UInt32.self)
                produced += Int(availableOut - remainingOut)
                if result == 1 {
                    break
                }
                if result != 0 {
                    if result == -5 && produced > 0 {
                        error = "gzip: truncated stream"
                    } else {
                        error = "gzip: inflate failed (\(result))"
                    }
                    return
                }
                if remainingOut == 0 {
                    let newCapacity = capacity * 2
                    let grown = UnsafeMutableRawPointer.allocate(byteCount: newCapacity, alignment: 1)
                    grown.copyMemory(from: output, byteCount: produced)
                    output.deallocate()
                    output = grown
                    capacity = newCapacity
                    stream.storeBytes(of: UInt64(UInt(bitPattern: output)), toByteOffset: 24, as: UInt64.self)
                    stream.storeBytes(of: UInt32(capacity - produced), toByteOffset: 32, as: UInt32.self)
                }
            }
        }
        if let error { throw PlayPlayError(error) }
        return Array(UnsafeBufferPointer(start: output.assumingMemoryBound(to: UInt8.self), count: produced))
    }
}
