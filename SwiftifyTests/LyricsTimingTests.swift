//
//  LyricsTimingTests.swift
//  SwiftifyTests
//
//  What an LRC file's stamps mean: the shapes LRCLIB and the other lyric libraries ship.
//

import Testing

@testable import Swiftify

struct LyricsTimingTests {
    @Test func `a line carries its stamp off the front`() {
        let lines = LRCText.lines(from: """
        [00:34.30] Look
        [00:37.00] away
        """)

        #expect(lines == [
            LyricsLine(startMs: 34_300, text: "Look"),
            LyricsLine(startMs: 37_000, text: "away"),
        ])
    }

    /// A chorus line is stamped once per time it comes, and it is one line of words.
    @Test func `a row may carry several stamps`() {
        let lines = LRCText.lines(from: "[00:10.00][01:20.50] Chorus")

        #expect(lines?.map(\.startMs) == [10_000, 80_500])
        #expect(lines?.map(\.text) == ["Chorus", "Chorus"])
    }

    /// One digit is tenths, two hundredths, three milliseconds — the fraction is not a count of
    /// the digits that happen to be there.
    @Test func `a fraction is tenths, hundredths or milliseconds`() {
        let lines = LRCText.lines(from: """
        [00:01.5] a
        [00:02.25] b
        [00:03.125] c
        """)

        #expect(lines?.map(\.startMs) == [1_500, 2_250, 3_125])
    }

    /// The tags LRC opens with name the artist and the length, not a moment at zero.
    @Test func `the tags a file opens with are not lines`() {
        let lines = LRCText.lines(from: """
        [ar:Librespot]
        [length:03:32]
        [00:01.00] First
        """)

        #expect(lines == [LyricsLine(startMs: 1_000, text: "First")])
    }

    /// Only the stamps at the front of a row are its own; one further in is part of the words.
    @Test func `a stamp inside a line is words`() {
        let lines = LRCText.lines(from: "[00:05.00] she said [00:06.00] no")

        #expect(lines == [LyricsLine(startMs: 5_000, text: "she said [00:06.00] no")])
    }

    @Test func `a break is not a line and a file of words alone has none`() {
        #expect(LRCText.lines(from: "[00:05.00]\n[00:09.00] words") == [LyricsLine(startMs: 9_000, text: "words")])
        #expect(LRCText.lines(from: "just words") == nil)
    }
}
