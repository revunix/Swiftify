//
//  LatinReadings.swift
//  Swiftify
//
//  Japanese kana, Korean and Chinese in Latin letters, ported from rustify's `latin.rs`.
//

import Foundation

/// Latin letters for Japanese kana, Korean and Chinese.
nonisolated enum LatinReadings {
    private static let syllables: [String: String] = {
        let pairs: [(String, String)] = [
            ("a", "あ"), ("i", "い"), ("u", "う"), ("e", "え"), ("o", "お"),
            ("ka", "か"), ("ki", "き"), ("ku", "く"), ("ke", "け"), ("ko", "こ"),
            ("ga", "が"), ("gi", "ぎ"), ("gu", "ぐ"), ("ge", "げ"), ("go", "ご"),
            ("sa", "さ"), ("shi", "し"), ("su", "す"), ("se", "せ"), ("so", "そ"),
            ("za", "ざ"), ("ji", "じ"), ("zu", "ず"), ("ze", "ぜ"), ("zo", "ぞ"),
            ("ta", "た"), ("chi", "ち"), ("tsu", "つ"), ("te", "て"), ("to", "と"),
            ("da", "だ"), ("ji", "ぢ"), ("zu", "づ"), ("de", "で"), ("do", "ど"),
            ("na", "な"), ("ni", "に"), ("nu", "ぬ"), ("ne", "ね"), ("no", "の"),
            ("ha", "は"), ("hi", "ひ"), ("fu", "ふ"), ("he", "へ"), ("ho", "ほ"),
            ("ba", "ば"), ("bi", "び"), ("bu", "ぶ"), ("be", "べ"), ("bo", "ぼ"),
            ("pa", "ぱ"), ("pi", "ぴ"), ("pu", "ぷ"), ("pe", "ぺ"), ("po", "ぽ"),
            ("ma", "ま"), ("mi", "み"), ("mu", "む"), ("me", "め"), ("mo", "も"),
            ("ya", "や"), ("yu", "ゆ"), ("yo", "よ"),
            ("ra", "ら"), ("ri", "り"), ("ru", "る"), ("re", "れ"), ("ro", "ろ"),
            ("wa", "わ"), ("i", "ゐ"), ("e", "ゑ"), ("o", "を"), ("vu", "ゔ"),
            ("a", "ぁ"), ("i", "ぃ"), ("u", "ぅ"), ("e", "ぇ"), ("o", "ぉ"), ("ya", "ゃ"), ("yu", "ゅ"), ("yo", "ょ"),
            ("kya", "きゃ"), ("kyu", "きゅ"), ("kyo", "きょ"), ("gya", "ぎゃ"), ("gyu", "ぎゅ"), ("gyo", "ぎょ"),
            ("sha", "しゃ"), ("shu", "しゅ"), ("she", "しぇ"), ("sho", "しょ"), ("ja", "じゃ"), ("ju", "じゅ"), ("je", "じぇ"), ("jo", "じょ"),
            ("cha", "ちゃ"), ("chu", "ちゅ"), ("che", "ちぇ"), ("cho", "ちょ"), ("nya", "にゃ"), ("nyu", "にゅ"), ("nyo", "にょ"),
            ("hya", "ひゃ"), ("hyu", "ひゅ"), ("hyo", "ひょ"), ("bya", "びゃ"), ("byu", "びゅ"), ("byo", "びょ"),
            ("pya", "ぴゃ"), ("pyu", "ぴゅ"), ("pyo", "ぴょ"), ("mya", "みゃ"), ("myu", "みゅ"), ("myo", "みょ"),
            ("rya", "りゃ"), ("ryu", "りゅ"), ("ryo", "りょ"), ("fa", "ふぁ"), ("fi", "ふぃ"), ("fe", "ふぇ"), ("fo", "ふぉ"),
            ("ti", "てぃ"), ("di", "でぃ"), ("dyu", "でゅ"), ("tu", "とぅ"), ("du", "どぅ"), ("wi", "うぃ"), ("we", "うぇ"), ("wo", "うぉ"),
            ("va", "ゔぁ"), ("vi", "ゔぃ"), ("ve", "ゔぇ"), ("vo", "ゔぉ"), ("tsa", "つぁ"), ("tse", "つぇ"), ("tso", "つぉ"),
        ]
        var table: [String: String] = [:]
        table.reserveCapacity(pairs.count)
        for (roman, kana) in pairs where table[kana] == nil {
            table[kana] = roman
        }
        return table
    }()

    private static func text(_ scalars: [Unicode.Scalar], start: Int, count: Int) -> String {
        var view = String.UnicodeScalarView()
        for index in start..<(start + count) {
            view.append(scalars[index])
        }
        return String(view)
    }

    /// Hiragana in Latin letters. What is something else stays.
    static func kana(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var double = false
        var index = 0

        while index < scalars.count {
            let scalar = scalars[index]
            var match: (roman: String, advance: Int)?

            if index + 1 < scalars.count {
                let two = Self.text(scalars, start: index, count: 2)
                if let roman = syllables[two] {
                    match = (roman, 2)
                }
            }
            if match == nil {
                let one = Self.text(scalars, start: index, count: 1)
                if let roman = syllables[one] {
                    match = (roman, 1)
                }
            }

            if let match {
                if double {
                    double = false
                    if let first = match.roman.unicodeScalars.first,
                       !"aiueo".unicodeScalars.contains(first)
                    {
                        if match.roman.hasPrefix("ch") {
                            out.append("t")
                        } else {
                            out.append(first)
                        }
                    }
                }
                for scalar in match.roman.unicodeScalars {
                    out.append(scalar)
                }
                index += match.advance
                continue
            }

            switch scalar.value {
            case 0x3063: // っ
                double = true
            case 0x30FC: // ー
                if let last = out.last, "aiueo".unicodeScalars.contains(last) {
                    out.append(last)
                }
            case 0x3093: // ん
                out.append("n")
                let next: Unicode.Scalar = index + 1 < scalars.count ? scalars[index + 1] : " "
                if "あいうえおやゆよ".unicodeScalars.contains(next) {
                    out.append("'")
                }
            default:
                out.append(LyricScript.sign(scalar))
            }
            index += 1
        }

        return String(out)
    }

    /// Korean by the Revised Romanization, written as it is spoken.
    static func korean(_ text: String) -> String {
        let first: [String] = ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"]
        let vowel: [String] = ["a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i"]
        let last: [(end: String, stays: String, goes: String)] = [
            ("", "", ""), ("k", "", "g"), ("k", "", "kk"), ("k", "k", "s"), ("n", "", "n"), ("n", "n", "j"), ("n", "", "n"), ("t", "", "d"),
            ("l", "", "r"), ("k", "l", "g"), ("m", "l", "m"), ("l", "l", "b"), ("l", "l", "s"), ("l", "l", "t"), ("p", "l", "p"), ("l", "", "r"),
            ("m", "", "m"), ("p", "", "b"), ("p", "p", "s"), ("t", "", "s"), ("t", "", "ss"), ("ng", "ng", ""), ("t", "", "j"), ("t", "", "ch"),
            ("k", "", "k"), ("t", "", "t"), ("p", "", "p"), ("", "", ""),
        ]

        func parts(_ scalar: Unicode.Scalar) -> (first: Int, vowel: Int, last: Int)? {
            guard scalar.value >= 0xAC00 else { return nil }
            let offset = Int(scalar.value - 0xAC00)
            guard offset < 11172 else { return nil }
            return (offset / 588, offset % 588 / 28, offset % 28)
        }

        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        // The first sound of the next syllable, where the one before changed it.
        var begin: String?
        var index = 0

        while index < scalars.count {
            let scalar = scalars[index]
            index += 1

            guard let (firstIndex, vowelIndex, lastIndex) = parts(scalar) else {
                out.append(LyricScript.sign(scalar))
                begin = nil
                continue
            }

            let lead = begin ?? first[firstIndex]
            begin = nil
            for scalar in lead.unicodeScalars {
                out.append(scalar)
            }
            for scalar in vowel[vowelIndex].unicodeScalars {
                out.append(scalar)
            }

            let ending = last[lastIndex]
            guard index < scalars.count,
                  let (nextFirstIndex, nextVowel, _) = parts(scalars[index])
            else {
                for scalar in ending.end.unicodeScalars {
                    out.append(scalar)
                }
                continue
            }

            let nextFirst = first[nextFirstIndex]
            // ㅎ is lost before a vowel, and makes ㄱ, ㄷ and ㅈ stronger.
            let breath = lastIndex == 6 || lastIndex == 15 || lastIndex == 27
            let newEnd: String
            let start: String

            if nextFirst.isEmpty, (lastIndex == 7 || lastIndex == 25), nextVowel == 20 {
                newEnd = ""
                start = lastIndex == 7 ? "j" : "ch"
            } else if nextFirst.isEmpty {
                newEnd = ending.stays
                start = ending.goes
            } else if nextFirst == "g", breath {
                newEnd = ending.end
                start = "k"
            } else if nextFirst == "d", breath {
                newEnd = ending.end
                start = "t"
            } else if nextFirst == "j", breath {
                newEnd = ending.end
                start = "ch"
            } else if nextFirst == "s", lastIndex == 27 {
                newEnd = ""
                start = "ss"
            } else if nextFirst == "n", lastIndex == 27 {
                newEnd = "n"
                start = "n"
            } else if (ending.end == "n" || ending.end == "l"), nextFirst == "r"
                        || (ending.end == "l" && nextFirst == "n")
            {
                newEnd = "l"
                start = "l"
            } else if ending.end == "k", nextFirst == "h" {
                newEnd = ""
                start = "k"
            } else if ending.end == "p", nextFirst == "h" {
                newEnd = ""
                start = "p"
            } else if ending.end == "t", nextFirst == "h" {
                newEnd = ""
                start = lastIndex == 22 ? "ch" : "t"
            } else if ending.end == "k", nextFirst == "n" || nextFirst == "m" {
                newEnd = "ng"
                start = nextFirst
            } else if ending.end == "t", nextFirst == "n" || nextFirst == "m" {
                newEnd = "n"
                start = nextFirst
            } else if ending.end == "p", nextFirst == "n" || nextFirst == "m" {
                newEnd = "m"
                start = nextFirst
            } else if (ending.end == "k" || ending.end == "ng"), nextFirst == "r" {
                newEnd = "ng"
                start = "n"
            } else if (ending.end == "p" || ending.end == "m"), nextFirst == "r" {
                newEnd = "m"
                start = "n"
            } else if ending.end == "t", nextFirst == "r" {
                newEnd = "n"
                start = "n"
            } else {
                newEnd = ending.end
                start = nextFirst
            }

            for scalar in newEnd.unicodeScalars {
                out.append(scalar)
            }
            begin = start
        }

        return String(out)
    }
}

/// Most common sounds of Chinese characters, from the first one Unicode has.
nonisolated struct PinyinReadings: Sendable {
    private static let from: UInt32 = 0x4E00
    private static let count = 0x5200

    private let data: [UInt8]
    private let sounds: [String]

    init?(bytes: [UInt8]) {
        guard bytes.count >= 2 * Self.count else { return nil }
        guard let text = String(bytes: bytes[(2 * Self.count)...], encoding: .utf8) else { return nil }
        self.data = bytes
        // `components` keeps empty entries, as Rust's `split(' ')` does; indices depend on it.
        self.sounds = text.components(separatedBy: " ")
    }

    private func sound(_ scalar: Unicode.Scalar) -> String? {
        guard scalar.value >= Self.from else { return nil }
        let index = Int(scalar.value - Self.from)
        guard index < Self.count else { return nil }
        let offset = Int(data[index]) | Int(data[Self.count + index]) << 8
        guard offset < sounds.count else { return nil }
        let sound = sounds[offset]
        return sound.isEmpty ? nil : sound
    }

    func read(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var before = false

        for scalar in text.unicodeScalars {
            let sound = self.sound(scalar)
            let last = out.last
            let afterWord = last.map { LyricScript.isAlphanumeric($0) || ",.!?;:".unicodeScalars.contains($0) } ?? false
            if (sound != nil && afterWord) || (before && LyricScript.isAlphanumeric(scalar) && sound == nil) {
                out.append(" ")
            }
            if let sound {
                for scalar in sound.unicodeScalars {
                    out.append(scalar)
                }
            } else {
                out.append(LyricScript.sign(scalar))
            }
            before = sound != nil
        }

        return String(out)
    }
}
