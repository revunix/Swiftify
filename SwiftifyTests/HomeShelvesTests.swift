//
//  HomeShelvesTests.swift
//  SwiftifyTests
//
//  What the start page draws of Spotify's shelves: one row per heading, not per shelf.
//

import Foundation
@testable import Swiftify
import Testing

/// The headings are the ones a real `home` response carried on 2026-12-04 — 30 shelves, 13 of
/// them holding a single item, "Made for you" sent four times — and the measures below are its:
/// the covers say whose a row is, so the artist named at the end of a heading is what a category
/// is split by.
@MainActor
struct HomeShelfRowsTests {
    private func section(
        _ title: String?,
        _ items: [HomeItem],
        recent: Bool = false,
        id: String = "spotify:section:\(UUID().uuidString)",
    ) -> HomeSection {
        HomeSection(id: id, title: title, items: items, isRecentlyPlayed: recent)
    }

    @Test func `shelves under one heading are one row`() {
        let rows = HomeShelfRows.rows(from: [
            section("Made for you", [.playlist("a")]),
            section("Made for you", [.playlist("b")]),
            section("Made for you", [.playlist("c")]),
        ])

        #expect(rows.count == 1)
        #expect(rows.first?.title == "Made for you")
        #expect(rows.first?.items == [.playlist("a"), .playlist("b"), .playlist("c")])
    }

    /// The artist is the only difference between these headings, and the cover carries it.
    @Test func `shelves named after an artist are one row under the heading they share`() {
        let rows = HomeShelfRows.rows(from: [
            section("More like Dr Donk", [.playlist("radio")]),
            section("For fans of Lekkerfaces", [.playlist("essentials")]),
            section("More like Digital Mindz", [.playlist("other")]),
            section("For fans of Devin Wild", [.playlist("wild")]),
        ])

        #expect(rows.map(\.title) == ["More like …", "For fans of …"])
        #expect(rows.first?.items == [.playlist("radio"), .playlist("other")])
    }

    /// A heading whose last words are capitalized for their own reason keeps them: the category
    /// must not join shelves Spotify meant apart, and "Made for you" is not "Made For revunix".
    @Test func `a heading that gains no shared prefix keeps its whole self`() {
        #expect(HomeShelfRows.category(of: "It's New Music Friday!") == "It's New Music Friday!")
        #expect(HomeShelfRows.category(of: "Made for you") == "Made for you")
        #expect(HomeShelfRows.category(of: "Made For revunix") == "Made For revunix")
        #expect(HomeShelfRows.category(of: "Electronic") == "Electronic")
    }

    @Test func `an entity on two shelves of one row is drawn once`() {
        let rows = HomeShelfRows.rows(from: [
            section("More like Detailed", [.playlist("mix")]),
            section("More like Dr Donk", [.playlist("mix"), .playlist("radio")]),
        ])

        #expect(rows.first?.items == [.playlist("mix"), .playlist("radio")])
    }

    @Test func `an untitled shelf is dropped and the contexts last played come first`() {
        let rows = HomeShelfRows.rows(from: [
            section(nil, [.album("shorts")]),
            section("Made for you", [.playlist("a")]),
            section("Recently played", [.album("last")], recent: true),
        ])

        #expect(rows.map(\.title) == ["Recently played", "Made for you"])
        #expect(rows.allSatisfy { !$0.items.isEmpty })
    }

    /// The DJ's card plays instead of opening a page, so its shelf must reach the view as a shelf
    /// of its own: kept even untitled, and never merged into a shelf that happens to share its
    /// name, where the flag would be lost and the card would navigate again.
    @Test func `the DJ's shelf keeps its own row and its flag`() {
        let dj = HomeSection(
            id: "spotify:section:dj",
            title: nil,
            items: [.playlist("37i9dQZF1EYkqdzj48dyYq")],
            isYourDJ: true,
        )

        let rows = HomeShelfRows.rows(from: [
            section("DJ", [.playlist("editorial")]),
            dj,
        ])

        #expect(rows.map(\.title) == ["DJ", ""])
        #expect(rows.map(\.isYourDJ) == [false, true])
        #expect(rows.last?.items == [.playlist("37i9dQZF1EYkqdzj48dyYq")])
    }
}
