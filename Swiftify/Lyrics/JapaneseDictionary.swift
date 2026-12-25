//
//  JapaneseDictionary.swift
//  Swiftify
//
//  Finds the most likely words of a Japanese text and how they are read. The IPADIC data
//  and the algorithm are ported from rustify's `japanese.rs`.
//

import Foundation

/// A word of a Japanese line, by its UTF-8 byte offsets.
nonisolated struct JapaneseToken: Equatable, Sendable {
    let start: Int
    let end: Int
    /// Kana, where the word has kanji and is known.
    let reading: String?
    let joins: Bool
    let opens: Bool
}

/// Furigana over kanji and romaji from IPADIC tokens.
nonisolated enum JapaneseReadings {
    private struct WordScalar {
        let scalar: Unicode.Scalar
        let start: Int
        let end: Int
    }

    private struct RubyPart {
        let first: Int
        let last: Int
        let byteStart: Int
        let byteEnd: Int
        let isKanji: Bool
    }

    private static func units(in bytes: [UInt8], from start: Int, to end: Int) -> [WordScalar] {
        var result: [WordScalar] = []
        var position = start
        while position < end {
            guard let (scalar, length) = ReadingsData.scalar(in: bytes, at: position) else { break }
            let next = min(position + length, end)
            result.append(WordScalar(scalar: scalar, start: position - start, end: next - start))
            position = next
        }
        return result
    }

    /// Shares out the reading of a word among its kanji. The kana between them say where it is
    /// cut; hardly a kanji has no kana of its own, so that is the last resort.
    private static func shares(
        parts: ArraySlice<RubyPart>,
        wordScalars: [Unicode.Scalar],
        reading: ArraySlice<Unicode.Scalar>,
    ) -> [Ruby]? {
        guard let part = parts.first else {
            return reading.isEmpty ? [] : nil
        }
        let rest = parts.dropFirst()

        if !part.isKanji {
            let kana = wordScalars[part.first..<part.last].map(LyricScript.hiragana)
            guard reading.count >= kana.count else { return nil }
            for (index, expected) in kana.enumerated() where reading[reading.startIndex + index] != expected {
                return nil
            }
            return shares(parts: rest, wordScalars: wordScalars, reading: reading.dropFirst(kana.count))
        }

        let count = part.last - part.first
        var candidates: [Int] = []
        if count <= reading.count {
            candidates.append(contentsOf: count...reading.count)
        }
        let upper = min(count, reading.count + 1)
        if upper > 1 {
            candidates.append(contentsOf: 1..<upper)
        }

        for n in candidates {
            guard let following = shares(parts: rest, wordScalars: wordScalars, reading: reading.dropFirst(n)) else {
                continue
            }
            let text = ReadingsData.string(scalars: reading.prefix(n))
            var result = following
            result.insert(Ruby(start: part.byteStart, end: part.byteEnd, text: text), at: 0)
            return result
        }
        return nil
    }

    /// Kana over the kanji of the line.
    static func furigana(line: String, tokens: [JapaneseToken]) -> [Ruby] {
        let bytes = Array(line.utf8)
        var out: [Ruby] = []

        for token in tokens {
            guard let reading = token.reading,
                  token.start >= 0, token.end >= token.start, token.end <= bytes.count
            else { continue }

            let word = units(in: bytes, from: token.start, to: token.end)
            var parts: [RubyPart] = []
            for (index, unit) in word.enumerated() {
                let kanji = LyricScript.isKanji(unit.scalar)
                if let last = parts.last, last.isKanji == kanji {
                    parts[parts.count - 1] = RubyPart(
                        first: last.first,
                        last: index + 1,
                        byteStart: last.byteStart,
                        byteEnd: unit.end,
                        isKanji: kanji,
                    )
                } else {
                    parts.append(RubyPart(
                        first: index,
                        last: index + 1,
                        byteStart: unit.start,
                        byteEnd: unit.end,
                        isKanji: kanji,
                    ))
                }
            }

            let readingScalars = Array(reading.unicodeScalars)
            let found = shares(
                parts: parts[...],
                wordScalars: word.map(\.scalar),
                reading: readingScalars[...],
            ) ?? []

            for ruby in found {
                out.append(Ruby(
                    start: token.start + ruby.start,
                    end: token.start + ruby.end,
                    text: ruby.text,
                ))
            }
        }

        return out
    }

    /// The line in Latin letters.
    static func romaji(line: String, tokens: [JapaneseToken]) -> String {
        // These end with は or へ, which are read in another way as particles.
        let topics: Set<String> = [
            "は", "では", "には", "とは", "ては", "または", "あるいは", "それでは", "こんにちは", "こんばんは",
        ]
        let openers: Set<Unicode.Scalar> = ["「", "『", "（", "(", "\"", "“"]
        let bytes = Array(line.utf8)
        var kana = String.UnicodeScalarView()
        var open = true

        for token in tokens {
            guard token.start >= 0, token.end >= token.start, token.end <= bytes.count else { continue }
            let word = String(decoding: bytes[token.start..<token.end], as: UTF8.self)
            var read = token.reading
                ?? ReadingsData.string(scalars: word.unicodeScalars.map(LyricScript.hiragana))

            if word == "へ" {
                read = "え"
            } else if topics.contains(word) {
                read.removeLast()
                read.append("わ")
            }

            let first = word.unicodeScalars.first
            let startsAlphanumeric = first.map(LyricScript.isAlphanumeric) ?? false
            let startsLongVowel = first.map { $0 == "ー" } ?? false
            let sign = !startsAlphanumeric && !startsLongVowel
            let opening = word.unicodeScalars.last.map { openers.contains($0) } ?? false
            let lastKana = kana.last
            let afterSmallTsuOrSpace = lastKana.map { $0 == "っ" || $0 == " " } ?? false

            if !(open || token.joins || (sign && !opening) || afterSmallTsuOrSpace) {
                kana.append(" ")
            }
            open = token.opens || opening
            for scalar in read.unicodeScalars {
                kana.append(scalar)
            }
        }

        return LatinReadings.kana(String(kana))
    }
}

/// IPADIC. The words are sorted, `at` and `readingAt` say where each one begins.
nonisolated struct JapaneseDictionary: Sendable {
    /// The costs in the file are divided by this.
    private static let step = 64
    /// Follows the word before it without a space in Latin letters.
    private static let joins: UInt8 = 1
    /// The same for short forms such as てる, but not for いる.
    private static let joinsShort: UInt8 = 2
    /// The word after it follows without a space.
    private static let opens: UInt8 = 4
    /// Letters after which a line is cut, so that no line takes long.
    private static let longest = 300

    let contexts: Int
    private let spacing: [UInt8]
    /// Cost of a word of one context after a word of another.
    private let matrix: [UInt8]
    private let text: [UInt8]
    private let at: [Int]
    private let context: [UInt16]
    private let cost: [Int16]
    /// Kana at the end of the word that are read as they are written.
    private let cut: [UInt8]
    private let readings: [UInt8]
    private let readingAt: [Int]

    private struct Node {
        let start: Int
        let context: Int
        let cost: Int
        let before: Int
        let word: Int?
    }

    private struct PartReader {
        let bytes: [UInt8]
        var offset = 0

        mutating func next() -> [UInt8]? {
            guard offset + 4 <= bytes.count else { return nil }
            let size = Int(bytes[offset])
                | Int(bytes[offset + 1]) << 8
                | Int(bytes[offset + 2]) << 16
                | Int(bytes[offset + 3]) << 24
            guard size >= 0 else { return nil }
            offset += 4
            guard offset + size <= bytes.count else { return nil }
            let part = Array(bytes[offset..<(offset + size)])
            offset += size
            return part
        }
    }

    init?(bytes: [UInt8]) {
        var reader = PartReader(bytes: bytes)
        guard let spacing = reader.next(),
              let matrix = reader.next(),
              let same = reader.next(),
              let ends = reader.next(),
              let tails = reader.next(),
              let contextLow = reader.next(),
              let contextHigh = reader.next(),
              let costLow = reader.next(),
              let costHigh = reader.next(),
              let cut = reader.next(),
              let readings = reader.next()
        else { return nil }

        let contextCount = min(contextLow.count, contextHigh.count)
        var context: [UInt16] = []
        context.reserveCapacity(contextCount)
        for index in 0..<contextCount {
            context.append(UInt16(contextLow[index]) | UInt16(contextHigh[index]) << 8)
        }

        let costCount = min(costLow.count, costHigh.count)
        var cost: [Int16] = []
        cost.reserveCapacity(costCount)
        for index in 0..<costCount {
            let raw = UInt16(costLow[index]) | UInt16(costHigh[index]) << 8
            cost.append(Int16(bitPattern: raw))
        }

        var text: [UInt8] = []
        text.reserveCapacity(3 << 20)
        var at: [Int] = []
        at.reserveCapacity(same.count + 1)
        var last = 0
        var tailOffset = 0
        let wordCount = min(same.count, ends.count)

        for index in 0..<wordCount {
            let copyCount = Int(same[index])
            let tailCount = Int(ends[index])
            let from = text.count
            guard last >= 0, last <= from, from - last >= copyCount, tailOffset + tailCount <= tails.count else {
                return nil
            }
            if copyCount > 0 {
                text.append(contentsOf: text[last..<(last + copyCount)])
            }
            if tailCount > 0 {
                text.append(contentsOf: tails[tailOffset..<(tailOffset + tailCount)])
            }
            tailOffset += tailCount
            last = from
            at.append(from)
        }
        at.append(text.count)

        var readingAt = [0]
        readingAt.reserveCapacity(wordCount + 1)
        for (index, byte) in readings.enumerated() where byte == 0 {
            readingAt.append(index + 1)
        }

        self.contexts = spacing.count
        self.spacing = spacing
        self.matrix = matrix
        self.text = text
        self.at = at
        self.context = context
        self.cost = cost
        self.cut = cut
        self.readings = readings
        self.readingAt = readingAt
    }

    private var wordCount: Int { at.count - 1 }

    private func matrixCost(_ from: Int, _ to: Int) -> Int {
        let index = from * contexts + to
        guard index >= 0, index < matrix.count else { return 0 }
        return Int(Int8(bitPattern: matrix[index]))
    }

    private func word(_ index: Int) -> ArraySlice<UInt8> {
        text[at[index]..<at[index + 1]]
    }

    private func reading(_ index: Int) -> String? {
        guard index >= 0, index < wordCount, index + 1 < readingAt.count else { return nil }
        let start = readingAt[index]
        let end = readingAt[index + 1]
        guard end > start, end - 1 <= readings.count else { return nil }
        let own = readings[start..<(end - 1)]
        if own.isEmpty { return nil }

        let startByte = at[index]
        let endByte = at[index + 1]
        guard startByte >= 0, endByte <= text.count, startByte <= endByte,
              let word = String(bytes: text[startByte..<endByte], encoding: .utf8)
        else { return nil }

        let wordScalars = Array(word.unicodeScalars)
        let kept = min(index < cut.count ? Int(cut[index]) : 0, wordScalars.count)
        var result = String.UnicodeScalarView()
        for byte in own {
            if byte == 0x57 {
                if let longVowel = Unicode.Scalar(0x30FC) { result.append(longVowel) }
            } else if let kana = Unicode.Scalar(0x3040 + UInt32(byte)) {
                result.append(kana)
            } else if let longVowel = Unicode.Scalar(0x30FC) {
                result.append(longVowel)
            }
        }
        if kept > 0 {
            for scalar in wordScalars[(wordScalars.count - kept)...] {
                result.append(scalar)
            }
        }
        return String(result)
    }

    private func compareWord(_ index: Int, to prefix: ArraySlice<UInt8>) -> Int {
        let start = at[index]
        let end = at[index + 1]
        let length = end - start
        let prefixLength = prefix.count
        let common = min(length, prefixLength)
        var offset = 0
        while offset < common {
            let left = text[start + offset]
            let right = prefix[prefix.startIndex + offset]
            if left < right { return -1 }
            if left > right { return 1 }
            offset += 1
        }
        if length < prefixLength { return -1 }
        if length > prefixLength { return 1 }
        return 0
    }

    private func wordStartsWith(_ index: Int, _ prefix: ArraySlice<UInt8>) -> Bool {
        let start = at[index]
        let length = at[index + 1] - start
        guard length >= prefix.count else { return false }
        var offset = 0
        while offset < prefix.count {
            if text[start + offset] != prefix[prefix.startIndex + offset] { return false }
            offset += 1
        }
        return true
    }

    private func lowerBound(_ from: Int, _ to: Int, before: (Int) -> Bool) -> Int {
        var low = from
        var high = to
        while low < high {
            let middle = (low + high) / 2
            if before(middle) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// Words that `text` begins with: which, and how long they are.
    private func beginnings(in bytes: [UInt8], from start: Int) -> [(word: Int, end: Int)] {
        var from = 0
        var to = context.count
        var out: [(word: Int, end: Int)] = []
        var position = start

        while position < bytes.count {
            guard let (_, length) = ReadingsData.scalar(in: bytes, at: position) else { break }
            position += length
            let end = position - start
            let prefix = bytes[start..<position]

            from = lowerBound(from, to) { compareWord($0, to: prefix) < 0 }
            to = lowerBound(from, to) { wordStartsWith($0, prefix) }
            if from == to { break }

            for index in from..<to {
                let wordLength = at[index + 1] - at[index]
                if wordLength == end {
                    out.append((index, end))
                } else {
                    break
                }
            }
        }

        return out
    }

    /// Words that are in no dictionary, with their context and cost in IPADIC.
    private func unknown(
        bytes: [UInt8],
        start: Int,
        first: Unicode.Scalar,
        found: inout [(end: Int, context: Int, cost: Int, word: Int?)],
    ) {
        enum Kind: Equatable {
            case kanji, hiragana, katakana, digit, letter, space, sign
        }

        func kind(_ scalar: Unicode.Scalar) -> Kind {
            if LyricScript.isKanji(scalar) { return .kanji }
            let value = scalar.value
            if value >= 0x3041, value <= 0x309F { return .hiragana }
            if (value >= 0x30A1 && value <= 0x30FF) || (value >= 0xFF66 && value <= 0xFF9F) {
                return .katakana
            }
            let character = Character(scalar)
            if character.isNumber { return .digit }
            if character.isLetter { return .letter }
            if character.isWhitespace { return .space }
            return .sign
        }

        let own = kind(first)
        var all = bytes.count - start
        var position = start
        while position < bytes.count {
            guard let (scalar, length) = ReadingsData.scalar(in: bytes, at: position) else { break }
            if kind(scalar) != own {
                all = position - start
                break
            }
            position += length
        }

        let context: Int
        let cost: Int
        switch own {
        case .kanji:
            context = 1285
            cost = 11426
        case .hiragana:
            context = 1285
            cost = 13069
        case .katakana:
            context = 1285
            cost = 9461
        case .digit:
            context = 1295
            cost = 27386
        case .letter:
            context = 1285
            cost = 13398
        case .space:
            context = 9
            cost = 8903
        case .sign:
            context = 5
            cost = 4769
        }

        if !found.isEmpty, own != .katakana { return }

        var ends = [ReadingsData.utf8Length(first)]
        if own == .kanji || own == .hiragana || own == .katakana {
            let secondStart = start + ReadingsData.utf8Length(first)
            if secondStart < start + all,
               let (_, secondLength) = ReadingsData.scalar(in: bytes, at: secondStart)
            {
                ends.append(ReadingsData.utf8Length(first) + secondLength)
            }
        }
        if own != .kanji, own != .sign {
            ends.append(all)
        }
        var unique: [Int] = []
        for end in ends where unique.last != end {
            unique.append(end)
        }
        found.append(contentsOf: unique.map {
            (end: $0, context: context, cost: cost / Self.step, word: nil)
        })
    }

    private func startsWithShortForm(_ bytes: [UInt8], at start: Int) -> Bool {
        guard let (scalar, _) = ReadingsData.scalar(in: bytes, at: start) else { return false }
        switch scalar {
        case "て", "で", "ち", "じ", "と", "ど":
            return true
        default:
            return false
        }
    }

    /// The words of `line` that fit together best.
    func split(_ line: String) -> [JapaneseToken] {
        let scalars = Array(line.unicodeScalars)
        let bytes: [UInt8]
        if scalars.count > Self.longest {
            bytes = Array(ReadingsData.string(scalars: scalars.prefix(Self.longest)).utf8)
        } else {
            bytes = Array(line.utf8)
        }
        guard !bytes.isEmpty else { return [] }

        var nodes: [Node] = [Node(start: 0, context: 0, cost: 0, before: 0, word: nil)]
        var ends = [[Int]](repeating: [], count: bytes.count + 1)
        ends[0] = [0]

        var position = 0
        while position < bytes.count {
            guard let (first, length) = ReadingsData.scalar(in: bytes, at: position) else { break }
            if !ends[position].isEmpty {
                var found: [(end: Int, context: Int, cost: Int, word: Int?)] = beginnings(in: bytes, from: position).map {
                    (end: $0.end, context: Int(context[$0.word]), cost: Int(cost[$0.word]), word: Optional($0.word))
                }
                unknown(bytes: bytes, start: position, first: first, found: &found)

                let previous = ends[position]
                for item in found {
                    let target = position + item.end
                    guard target <= bytes.count, let firstNode = previous.first else { continue }

                    var bestNode = firstNode
                    var bestCost = nodes[firstNode].cost + matrixCost(nodes[firstNode].context, item.context)
                    for candidate in previous.dropFirst() {
                        let candidateCost = nodes[candidate].cost + matrixCost(nodes[candidate].context, item.context)
                        if candidateCost < bestCost {
                            bestCost = candidateCost
                            bestNode = candidate
                        }
                    }

                    nodes.append(Node(
                        start: position,
                        context: item.context,
                        cost: bestCost + item.cost,
                        before: bestNode,
                        word: item.word,
                    ))
                    ends[target].append(nodes.count - 1)
                }
            }
            position += length
        }

        var closeNode: Int?
        var closeCost = Int.max
        for candidate in ends[bytes.count] {
            let candidateCost = nodes[candidate].cost + matrixCost(nodes[candidate].context, 0)
            if closeNode == nil || candidateCost < closeCost {
                closeNode = candidate
                closeCost = candidateCost
            }
        }

        var nodeIndex = closeNode ?? 0
        var end = bytes.count
        var out: [JapaneseToken] = []
        while nodeIndex != 0 {
            let node = nodes[nodeIndex]
            let spacing = node.context < spacing.count ? self.spacing[node.context] : 0
            let short = spacing == Self.joinsShort && startsWithShortForm(bytes, at: node.start)
            out.append(JapaneseToken(
                start: node.start,
                end: end,
                reading: node.word.flatMap { self.reading($0) },
                joins: spacing == Self.joins || short,
                opens: spacing == Self.opens,
            ))
            end = node.start
            nodeIndex = node.before
        }
        out.reverse()
        return out
    }
}
