//
//  Readings.swift
//  Swiftify
//
//  Offline readings for lyrics: kana over Japanese kanji, and Latin letters for Japanese,
//  Korean and Chinese. Ported from rustify's `readings` module; the dictionaries ship in
//  `Lyrics/data` with their notices in `Lyrics/data/NOTICE.md`.
//

import Compression
import Foundation

/// Which writing system a scalar belongs to, as rustify's readings use it.
nonisolated enum LyricScript {
    /// Kanji, including the few marks IPADIC treats as kanji.
    static func isKanji(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
            true
        default:
            scalar.value == 0x3005 || scalar.value == 0x3006 || scalar.value == 0x30F6
        }
    }

    /// Hiragana and katakana, with the kanji-like marks left out.
    static func isKana(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        let inRange = (0x3041...0x3096).contains(value) || (0x30A1...0x30FA).contains(value)
        return inRange && !isKanji(scalar)
    }

    /// A Hangul syllable.
    static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        (0xAC00...0xD7A3).contains(scalar.value)
    }

    /// The hiragana of a katakana; other scalars stay.
    static func hiragana(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        guard scalar.value >= 0x30A1, scalar.value <= 0x30F4 else { return scalar }
        return Unicode.Scalar(scalar.value - 0x60) ?? scalar
    }

    /// Signs of East Asian text as the ones that go with Latin letters.
    static func sign(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        switch scalar.value {
        case 0x3001, 0xFF0C:
            ","
        case 0x3002, 0xFF0E:
            "."
        case 0x300C, 0x300D, 0x300E, 0x300F:
            "\""
        case 0x3000:
            " "
        case 0xFF01...0xFF5E:
            Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar
        default:
            scalar
        }
    }

    static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        let character = Character(scalar)
        return character.isLetter || character.isNumber
    }
}

/// Kana over a part of a line, by its UTF-8 byte offsets.
nonisolated struct Ruby: Equatable, Hashable, Sendable {
    let start: Int
    let end: Int
    let text: String

    init(start: Int, end: Int, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }

    /// The part of `line` this reading is written over, or nil when the offsets do not fit.
    func range(in line: String) -> Range<String.Index>? {
        let utf8 = line.utf8
        guard start >= 0, end >= start, end <= utf8.count else { return nil }
        let lower = utf8.index(utf8.startIndex, offsetBy: start)
        let upper = utf8.index(utf8.startIndex, offsetBy: end)
        return lower..<upper
    }

    /// The text of `line` this reading is written over.
    func substring(in line: String) -> String? {
        guard let range = range(in: line) else { return nil }
        return String(line[range])
    }
}

/// How a line is read: kana over its kanji, and the line in Latin letters.
nonisolated struct LineReading: Equatable, Sendable {
    var ruby: [Ruby]
    /// The line in Latin letters, where it is not written in them.
    var roman: String

    init(ruby: [Ruby] = [], roman: String = "") {
        self.ruby = ruby
        self.roman = roman
    }

    static let empty = LineReading()

    var hasRuby: Bool { !ruby.isEmpty }

    var hasRoman: Bool {
        roman.unicodeScalars.contains { !Character($0).isWhitespace }
    }

    var isEmpty: Bool { ruby.isEmpty && roman.isEmpty }
}

/// Inflates zlib data and finds the bundled reading dictionaries.
nonisolated enum ReadingsData {
    /// The zlib in the files is a two-byte header, raw DEFLATE, and a four-byte checksum.
    /// `COMPRESSION_ZLIB` decodes the raw DEFLATE, so the frame is stripped first.
    static func inflate(_ data: Data) -> Data? {
        guard data.count > 6 else { return nil }
        let payloadSize = data.count - 6
        let chunkSize = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer {
            buffer.deallocate()
            stream.deallocate()
        }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            return nil
        }
        defer { compression_stream_destroy(stream) }

        var output = Data()
        var status = COMPRESSION_STATUS_ERROR
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.pointee.src_ptr = base.advanced(by: 2)
            stream.pointee.src_size = payloadSize
            stream.pointee.dst_ptr = buffer
            stream.pointee.dst_size = chunkSize

            while true {
                status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.pointee.dst_size
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
                if status != COMPRESSION_STATUS_OK {
                    break
                }
                // No input and no output left while the stream still says "more": it cannot finish.
                if produced == 0, stream.pointee.src_size == 0 {
                    status = COMPRESSION_STATUS_ERROR
                    break
                }
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunkSize
            }
        }
        return status == COMPRESSION_STATUS_END ? output : nil
    }

    /// The UTF-8 scalar at a byte offset and how many bytes it takes.
    static func scalar(in bytes: [UInt8], at index: Int) -> (scalar: Unicode.Scalar, length: Int)? {
        guard index >= 0, index < bytes.count else { return nil }
        let first = bytes[index]
        let length: Int
        if first < 0x80 {
            length = 1
        } else if first & 0xE0 == 0xC0 {
            length = 2
        } else if first & 0xF0 == 0xE0 {
            length = 3
        } else if first & 0xF8 == 0xF0 {
            length = 4
        } else {
            length = 1
        }
        guard index + length <= bytes.count else { return nil }
        let text = String(decoding: bytes[index..<(index + length)], as: UTF8.self)
        guard let scalar = text.unicodeScalars.first else { return nil }
        return (scalar, length)
    }

    static func utf8Length(_ scalar: Unicode.Scalar) -> Int {
        let value = scalar.value
        if value < 0x80 { return 1 }
        if value < 0x800 { return 2 }
        if value < 0x10000 { return 3 }
        return 4
    }

    static func string<S: Sequence>(scalars: S) -> String where S.Element == Unicode.Scalar {
        var view = String.UnicodeScalarView()
        for scalar in scalars {
            view.append(scalar)
        }
        return String(view)
    }
}

/// The reading dictionaries, loaded lazily from whichever bundle ships the resources.
nonisolated enum ReadingsResources {
    private final class BundleToken {}

    static let japanese: JapaneseDictionary? = resource(named: "japanese")
        .flatMap(ReadingsData.inflate)
        .flatMap { JapaneseDictionary(bytes: Array($0)) }

    static let chinese: PinyinReadings? = resource(named: "chinese")
        .flatMap(ReadingsData.inflate)
        .flatMap { PinyinReadings(bytes: Array($0)) }

    private static func resource(named name: String) -> Data? {
        var bundles: [Bundle] = [.main]
        let own = Bundle(for: BundleToken.self)
        if own.bundleURL != Bundle.main.bundleURL {
            bundles.append(own)
        }
        for bundle in bundles {
            for subdirectory in [nil, "data", "Lyrics/data"] as [String?] {
                if let url = bundle.url(forResource: name, withExtension: "bin", subdirectory: subdirectory) {
                    return try? Data(contentsOf: url)
                }
            }
            if let url = bundle.url(forResource: "\(name).bin", withExtension: nil) {
                return try? Data(contentsOf: url)
            }
        }
        return nil
    }
}

// MARK: - Public readings API

/// Reads lyric lines without sending anything anywhere.
nonisolated enum LyricsReadings {
    /// Whether a set of lines has something to write over the words and in Latin letters.
    struct Availability: Equatable, Sendable {
        let showsFurigana: Bool
        let showsRomanization: Bool
    }

    /// The same test as rustify's `wanted`: furigana need kanji and kana together, while Latin
    /// letters are useful for kanji, kana or Hangul.
    static func availability(in lines: [String]) -> Availability {
        var kanji = false
        var kana = false
        var hangul = false
        for line in lines {
            for scalar in line.unicodeScalars {
                if LyricScript.isHangul(scalar) {
                    hangul = true
                } else if LyricScript.isKana(scalar) {
                    kana = true
                } else if LyricScript.isKanji(scalar) {
                    kanji = true
                }
            }
            if kanji, kana, hangul { break }
        }
        return Availability(
            showsFurigana: kanji && kana,
            showsRomanization: kanji || kana || hangul,
        )
    }

    /// Reads every line. Synchronous, and meant to be called off the main actor.
    static func read(_ lines: [String]) -> [LineReading] {
        let hasKana = lines.contains { line in
            line.unicodeScalars.contains(where: LyricScript.isKana)
        }
        let hasKanji = lines.contains { line in
            line.unicodeScalars.contains(where: LyricScript.isKanji)
        }

        // Kanji alone may be Chinese; the lines around them tell.
        let japanese = hasKana ? ReadingsResources.japanese : nil
        let pinyin = (japanese == nil && hasKanji) ? ReadingsResources.chinese : nil

        return lines.map { line in
            let scalars = line.unicodeScalars

            if scalars.contains(where: LyricScript.isHangul) {
                return LineReading(roman: LatinReadings.korean(line))
            }

            if let japanese, scalars.contains(where: { LyricScript.isKana($0) || LyricScript.isKanji($0) }) {
                let tokens = japanese.split(line)
                return LineReading(
                    ruby: JapaneseReadings.furigana(line: line, tokens: tokens),
                    roman: JapaneseReadings.romaji(line: line, tokens: tokens),
                )
            }

            if let pinyin, scalars.contains(where: LyricScript.isKanji) {
                return LineReading(roman: pinyin.read(line))
            }

            return LineReading()
        }
    }

    /// The readings for a set of lines, cached and worked out off the main actor.
    static func readings(for lines: [String]) async -> [LineReading] {
        await LyricsReadingsCache.shared.readings(for: lines)
    }
}

/// Keeps the last sets of readings, so scrolling back to a track costs nothing.
actor LyricsReadingsCache {
    static let shared = LyricsReadingsCache()

    private var cache: [[String]: [LineReading]] = [:]
    private var order: [[String]] = []
    private let limit = 16

    func readings(for lines: [String]) -> [LineReading] {
        if let cached = cache[lines] {
            return cached
        }
        let result = LyricsReadings.read(lines)
        cache[lines] = result
        order.append(lines)
        while order.count > limit {
            let oldest = order.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        return result
    }
}
