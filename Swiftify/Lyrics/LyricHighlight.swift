//
//  LyricHighlight.swift
//  Swiftify
//
//  Where the sung line is, how much of it has been sung, and which words have been reached.
//  Line times are the only timings the lyrics sources carry, so progress inside a line is
//  interpolated from them.
//

import Foundation

/// How the line being sung is marked while it plays.
nonisolated enum LyricHighlightMode: String, CaseIterable, Hashable, Sendable {
    /// The whole active line is lit, as the drawer always has.
    case line
    /// Words light one after another across the active line.
    case word
    /// The active line fills from left to right.
    case fill
}

/// One word of a line, by its UTF-8 byte offsets. Whitespace is not a word.
nonisolated struct LyricWord: Equatable, Hashable, Sendable {
    let start: Int
    let end: Int
    let text: String

    init(start: Int, end: Int, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }

    /// The word's part of `line`, where the offsets still fit.
    func range(in line: String) -> Range<String.Index>? {
        let utf8 = line.utf8
        guard start >= 0, end >= start, end <= utf8.count else { return nil }
        let lower = utf8.index(utf8.startIndex, offsetBy: start)
        let upper = utf8.index(utf8.startIndex, offsetBy: end)
        return lower..<upper
    }

    /// The text of `line` the word covers.
    func substring(in line: String) -> String? {
        guard let range = range(in: line) else { return nil }
        return String(line[range])
    }
}

/// Line and word timings, and the word splitting karaoke modes use.
nonisolated enum LyricTiming {
    /// How long a last line, or a line with no later stamp, is taken to last when the track
    /// length does not end sooner.
    static let fallbackDurationMs = 4_000

    /// The last line that has started, which is the one being sung.
    static func activeIndex(in lines: [LyricsLine], at positionMs: Int) -> Int? {
        var low = 0
        var high = lines.count - 1
        var found: Int?

        while low <= high {
            let middle = (low + high) / 2
            if lines[middle].startMs <= positionMs {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }

        return found
    }

    /// A line lasts until the next one with a later stamp. The last line gets a short tail
    /// bounded by the track's end, rather than filling during a long outro.
    static func endMs(of lines: [LyricsLine], at index: Int, trackDurationMs: Int = 0) -> Int {
        guard index >= 0, index < lines.count else { return 0 }
        let start = lines[index].startMs
        var next = index + 1
        while next < lines.count {
            if lines[next].startMs > start {
                return lines[next].startMs
            }
            next += 1
        }
        let fallback = start + fallbackDurationMs
        if trackDurationMs > start {
            return min(fallback, trackDurationMs)
        }
        return fallback
    }

    /// How far through the line the position is, from 0 to 1.
    static func progress(positionMs: Int, startMs: Int, endMs: Int) -> Double {
        guard endMs > startMs else {
            return positionMs >= startMs ? 1 : 0
        }
        let raw = Double(positionMs - startMs) / Double(endMs - startMs)
        return min(max(raw, 0), 1)
    }

    /// The active line's progress, using the line timings around it.
    static func progress(at positionMs: Int, in lines: [LyricsLine], index: Int, trackDurationMs: Int = 0) -> Double {
        guard index >= 0, index < lines.count else { return 0 }
        return progress(
            positionMs: positionMs,
            startMs: lines[index].startMs,
            endMs: endMs(of: lines, at: index, trackDurationMs: trackDurationMs),
        )
    }

    /// Splits a line into the words a karaoke mode lights up: whitespace-separated words stay
    /// whole, while kanji and kana are one word each because Japanese writes them without
    /// spaces. Trailing CJK punctuation and the long-vowel mark stay with the character before.
    static func words(in text: String) -> [LyricWord] {
        let characters = Array(text)
        guard !characters.isEmpty else { return [] }

        var byteStarts: [Int] = []
        byteStarts.reserveCapacity(characters.count + 1)
        var offset = 0
        for character in characters {
            byteStarts.append(offset)
            offset += String(character).utf8.count
        }
        byteStarts.append(offset)

        func isCJK(_ character: Character) -> Bool {
            character.unicodeScalars.contains { LyricScript.isKanji($0) || LyricScript.isKana($0) }
        }

        func isTrailingPunctuation(_ character: Character) -> Bool {
            character.unicodeScalars.contains { scalar in
                switch scalar.value {
                case 0x30FC: true // ー
                case 0x3001...0x303F: true // CJK symbols and punctuation
                case 0xFF01...0xFF60: true // fullwidth signs
                default: false
                }
            }
        }

        var words: [LyricWord] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isWhitespace {
                index += 1
                continue
            }

            if isCJK(character) {
                var end = index + 1
                while end < characters.count,
                      !characters[end].isWhitespace,
                      isTrailingPunctuation(characters[end])
                {
                    end += 1
                }
                words.append(LyricWord(
                    start: byteStarts[index],
                    end: byteStarts[end],
                    text: String(characters[index..<end]),
                ))
                index = end
                continue
            }

            var end = index + 1
            while end < characters.count,
                  !characters[end].isWhitespace,
                  !isCJK(characters[end])
            {
                end += 1
            }
            words.append(LyricWord(
                start: byteStarts[index],
                end: byteStarts[end],
                text: String(characters[index..<end]),
            ))
            index = end
        }
        return words
    }

    /// The word being sung at a progress through the line, weighted by word length so longer
    /// words take a larger share of the line.
    static func wordIndex(at progress: Double, in words: [LyricWord]) -> Int? {
        guard !words.isEmpty else { return nil }
        let clamped = min(max(progress, 0), 1)
        let weights = words.map { max(1, $0.text.count) }
        let total = weights.reduce(0, +)
        let target = clamped * Double(total)

        var cumulative = 0.0
        for (index, weight) in weights.enumerated() {
            cumulative += Double(weight)
            if target < cumulative {
                return index
            }
        }
        return words.count - 1
    }

    /// The word that contains a UTF-8 byte offset, where one does.
    static func wordIndex(containingByte offset: Int, in words: [LyricWord]) -> Int? {
        words.firstIndex { offset >= $0.start && offset < $0.end }
    }
}
