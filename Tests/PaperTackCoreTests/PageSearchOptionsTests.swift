import CoreGraphics
import Foundation
import Testing
@testable import PaperTackCore

/// Acrobat's find options: Match Case keeps capitals and small letters as
/// typed (accents still do not count), Whole Words leaves out the same
/// letters inside longer words, and either way a hit lights the right words.
@Suite struct PageSearchOptionsTests {
    private typealias Fragment = PageTextLayout.Fragment
    private typealias Line = PageTextLayout.Line

    private func words(_ texts: [String]) -> PageTextLayout {
        PageTextLayout(lines: [Line(fragments: texts.enumerated().map { index, text in
            Fragment(text: text, box: .exact(x: 0.1 + Double(index) * 0.15, y: 0.1, width: 0.1, height: 0.03), spaceAfter: true)
        }, origin: .recognized)])
    }

    /// A character a fragment, as a digital PDF gives them.
    private func characters(_ text: String) -> PageTextLayout {
        var fragments: [Fragment] = []
        for (column, character) in text.enumerated() {
            if character == " " {
                if !fragments.isEmpty { fragments[fragments.count - 1].spaceAfter = true }
            } else {
                fragments.append(Fragment(text: String(character),
                                          box: .exact(x: 0.1 + Double(column) * 0.02, y: 0.1, width: 0.02, height: 0.03)))
            }
        }
        return PageTextLayout(lines: [Line(fragments: fragments, origin: .embedded)])
    }

    private func hits(_ query: String, _ layout: PageTextLayout, _ options: PageSearchOptions = []) throws -> [Range<Int>] {
        layout.searchText.ranges(of: try #require(PageSearchQuery(query)), options: options)
    }

    @Test func matchCaseKeepsCapitalsAsTyped() throws {
        let layout = words(["Total", "total", "TOTAL"])
        #expect(try hits("total", layout).count == 3)
        #expect(try hits("total", layout, .matchCase).count == 1)
        #expect(try hits("Total", layout, .matchCase).count == 1)
        #expect(try hits("TOTAL", layout, .matchCase).count == 1)
        #expect(try hits("ToTaL", layout, .matchCase).isEmpty)
    }

    @Test func matchCaseStillLooksPastAccents() throws {
        let layout = words(["Résumé", "résumé"])
        #expect(try hits("Resume", layout, .matchCase).count == 1)
        #expect(try hits("resume", layout, .matchCase).count == 1)
    }

    @Test func wholeWordsLeavesOutLettersInsideLongerWords() throws {
        let layout = words(["cat", "category", "concat", "cat.", "(cat)", "cats"])
        #expect(try hits("cat", layout).count == 6)
        #expect(try hits("cat", layout, .wholeWords).count == 3, "cat, cat. and (cat)")
        #expect(try hits("cat category", layout, .wholeWords).count == 1, "a phrase of whole words")
    }

    /// A whole word can start inside a longer match that was not one.
    @Test func aWholeWordInsideAnOverlapIsStillFound() throws {
        #expect(try hits("aa", words(["aaa", "aa"]), .wholeWords).count == 1)
    }

    @Test func bothTogether() throws {
        let layout = words(["Total", "total", "Totals", "TOTAL"])
        #expect(try hits("Total", layout, [.matchCase, .wholeWords]).count == 1)
        #expect(try hits("Total", layout, .matchCase).count == 2, "Total and Totals")
    }

    /// Folding case lengthens ß to ss, so a hit after it is moved back onto
    /// the folded text and lights exactly its letters (a box a character).
    @Test func aHitAfterALengthenedLetterLightsTheRightLetters() throws {
        let layout = characters("Straße Total")
        let found = try hits("Total", layout, .matchCase)
        #expect(found.count == 1)
        let box = try #require(layout.boxes(for: found).first?.first)
        // "Total" starts in column 7 and is five letters, each 0.02 wide.
        #expect(abs(box.x - 0.24) < 0.001 && abs(box.width - 0.10) < 0.001, "\(box)")
    }

    /// Text a character a fragment, as a digital PDF gives it.
    @Test func wordsArrivingACharacterAtATimeAreWholeWords() throws {
        let layout = characters("Contract contractor Contract")
        #expect(try hits("contract", layout, .wholeWords).count == 2)
        #expect(try hits("Contract", layout, [.matchCase, .wholeWords]).count == 2)
        #expect(try hits("contract", layout, [.matchCase]).count == 1, "only contractor's lower-case letters")
        let first = try #require(try hits("contract", layout, .wholeWords).first)
        let box = try #require(layout.boxes(for: [first]).first?.first)
        #expect(abs(box.x - 0.1) < 0.001 && abs(box.width - 0.16) < 0.001, "the first word's eight letters: \(box)")
    }

    @Test func noOptionsMatchesAsBefore() throws {
        let layout = words(["Budget", "budgets"])
        #expect(try hits("budget", layout) == layout.searchText.ranges(of: try #require(PageSearchQuery("budget"))))
        #expect(try hits("budget", layout).count == 2)
    }
}
