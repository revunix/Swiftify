//
//  LyricReadingsTests.swift
//  SwiftifyTests
//
//  Offline readings and karaoke timings: the sample lines and expected readings come from
//  rustify's readings tests, and the timing checks cover the interpolation around them.
//

import Foundation
@testable import Swiftify
import Testing

struct LyricReadingsTests {
    private func over(_ lines: [String]) -> [String] {
        let readings = LyricsReadings.read(lines)
        return zip(lines, readings).map { line, reading in
            reading.ruby
                .map { "\($0.substring(in: line) ?? "?")=\($0.text)" }
                .joined(separator: " ")
        }
    }

    private func roman(_ lines: [String]) -> [String] {
        LyricsReadings.read(lines).map(\.roman)
    }

    @Test func `kana stand over the kanji they belong to`() {
        let found = over([
            "春が来た　山に来た",
            "東京の大きい空を見上げて",
            "もう一度だけ歌いたいと思った夜のこと",
            "私は学校へ行く",
            "新聞を読んでいる",
            "今日は一人で帰った",
            "お茶とコーヒー",
            "人々の声が聞こえる",
            "取り引き",
        ])

        #expect(found == [
            "春=はる 来=き 山=やま 来=き",
            "東京=とうきょう 大=おお 空=そら 見上=みあ",
            "一度=いちど 歌=うた 思=おも 夜=よる",
            "私=わたし 学校=がっこう 行=い",
            "新聞=しんぶん 読=よ",
            "今日=きょう 一人=ひとり 帰=かえ",
            "茶=ちゃ",
            "人々=ひとびと 声=こえ 聞=き",
            "取=と 引=ひ",
        ])
    }

    @Test func `ruby offsets point at the parts of the line`() {
        let line = "東京の大きい空"
        let reading = LyricsReadings.read([line])[0]

        #expect(reading.ruby.map { $0.substring(in: line) } == ["東京", "大", "空"])
        #expect(reading.ruby.map(\.text) == ["とうきょう", "おお", "そら"])
        #expect(reading.ruby.allSatisfy { $0.range(in: line) != nil })
    }

    @Test func `japanese in latin letters has words`() {
        #expect(roman([
            "春が来た",
            "私は学校へ行った。",
            "知らないよ、ねえ",
            "見てるのはコーヒー",
            "Hello 世界の果て",
            "「本屋」でマッチを",
        ]) == [
            "haru ga kita",
            "watashi wa gakkou e itta.",
            "shiranai yo, nee",
            "miteru no wa koohii",
            "Hello sekai no hate",
            "\"hon'ya\" de matchi o",
        ])
    }

    @Test func `korean is written as it is spoken`() {
        let cases = [
            ("한국어", "hangugeo"), ("꽃피는 산골", "kkotpineun sangol"), ("독립문", "dongnimmun"),
            ("신라", "silla"), ("설날", "seollal"), ("국물", "gungmul"), ("같이", "gachi"),
            ("좋다", "jota"), ("좋아", "joa"), ("않는", "anneun"), ("없어", "eopseo"),
            ("읽어요", "ilgeoyo"), ("사랑해, oh", "saranghae, oh"), ("왕십리", "wangsimni"),
            ("축하", "chuka"), ("있어", "isseo"),
        ]
        for (line, want) in cases {
            #expect(roman([line]) == [want], "\(line)")
        }
    }

    @Test func `chinese has tones and is told from japanese`() {
        #expect(roman(["春天来了，我们走吧", "OK 你好"]) == [
            "chūn tiān lái le, wǒ men zǒu ba",
            "OK nǐ hǎo",
        ])
        #expect(roman(["春天", "そら"])[1] == "sora")

        #expect(LyricsReadings.availability(in: ["春天"]) == .init(showsFurigana: false, showsRomanization: true))
        #expect(LyricsReadings.availability(in: ["春", "そら"]) == .init(showsFurigana: true, showsRomanization: true))
        #expect(LyricsReadings.availability(in: ["나"]) == .init(showsFurigana: false, showsRomanization: true))
        #expect(LyricsReadings.availability(in: ["la", "Привет"]) == .init(showsFurigana: false, showsRomanization: false))
    }

    @Test func `odd lines do no harm`() {
        let odd = [
            "", " ", "っ", "ー", "んあ", "龘龘龘", "𠮷野家で🎵", "ッッ!",
            String(repeating: "あ", count: 900), String(repeating: "漢字", count: 400),
        ]
        for line in odd {
            let readings = LyricsReadings.read([line, "そら"])
            #expect(readings.count == 2)
            for ruby in readings[0].ruby {
                #expect(ruby.substring(in: line) != nil, "\(line)")
                #expect(!ruby.text.isEmpty, "\(line)")
            }
        }
    }

    @Test func `readings are cached asynchronously`() async {
        let lines = ["春が来た", "Hello"]
        let first = await LyricsReadings.readings(for: lines)
        let second = await LyricsReadings.readings(for: lines)

        #expect(first == second)
        #expect(first[0].roman == "haru ga kita")
        #expect(first[1] == .empty)
    }

    // MARK: - Splitting and timings

    @Test func `words keep spaced words whole and split kana by character`() {
        #expect(LyricTiming.words(in: "Hello 世界の果て").map(\.text) == ["Hello", "世", "界", "の", "果", "て"])
        #expect(LyricTiming.words(in: "春が来た　山に来た").map(\.text) == ["春", "が", "来", "た", "山", "に", "来", "た"])
        #expect(LyricTiming.words(in: "Hello, world!").map(\.text) == ["Hello,", "world!"])
        #expect(LyricTiming.words(in: "春が来た。").map(\.text) == ["春", "が", "来", "た。"])
        #expect(LyricTiming.words(in: "   ").isEmpty)

        let line = "Hello 世界"
        for word in LyricTiming.words(in: line) {
            #expect(word.substring(in: line) == word.text)
        }
    }

    @Test func `word progress follows the line weights`() {
        let words = LyricTiming.words(in: "Hello world")
        #expect(words.count == 2)
        #expect(LyricTiming.wordIndex(at: 0, in: words) == 0)
        #expect(LyricTiming.wordIndex(at: 0.49, in: words) == 0)
        #expect(LyricTiming.wordIndex(at: 0.5, in: words) == 1)
        #expect(LyricTiming.wordIndex(at: 1, in: words) == 1)

        let uneven = LyricTiming.words(in: "A world")
        #expect(LyricTiming.wordIndex(at: 0.1, in: uneven) == 0)
        #expect(LyricTiming.wordIndex(at: 0.2, in: uneven) == 1)

        #expect(LyricTiming.wordIndex(at: 0.5, in: []) == nil)
    }

    @Test func `line timings end at the next stamp and interpolate within the line`() {
        let lines = [
            LyricsLine(startMs: 1_000, text: "a"),
            LyricsLine(startMs: 4_000, text: "b"),
            LyricsLine(startMs: 6_000, text: "c"),
        ]

        #expect(LyricTiming.endMs(of: lines, at: 0) == 4_000)
        #expect(LyricTiming.endMs(of: lines, at: 1) == 6_000)
        #expect(LyricTiming.endMs(of: lines, at: 2, trackDurationMs: 20_000) == 10_000)
        #expect(LyricTiming.endMs(of: lines, at: 2, trackDurationMs: 9_000) == 9_000)

        #expect(LyricTiming.progress(positionMs: 2_500, startMs: 1_000, endMs: 4_000) == 0.5)
        #expect(LyricTiming.progress(positionMs: 0, startMs: 1_000, endMs: 4_000) == 0)
        #expect(LyricTiming.progress(positionMs: 9_000, startMs: 1_000, endMs: 4_000) == 1)
        #expect(LyricTiming.progress(at: 2_500, in: lines, index: 0) == 0.5)

        #expect(LyricTiming.activeIndex(in: lines, at: 999) == nil)
        #expect(LyricTiming.activeIndex(in: lines, at: 1_000) == 0)
        #expect(LyricTiming.activeIndex(in: lines, at: 4_500) == 1)
        #expect(LyricTiming.activeIndex(in: lines, at: 9_000) == 2)

        let repeated = [
            LyricsLine(startMs: 1_000, text: "a"),
            LyricsLine(startMs: 1_000, text: "a"),
            LyricsLine(startMs: 3_000, text: "b"),
        ]
        #expect(LyricTiming.endMs(of: repeated, at: 0) == 3_000)
    }
}
