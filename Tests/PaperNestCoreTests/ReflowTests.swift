import CoreGraphics
import Foundation
import Testing
@testable import PaperNestCore

/// A page's lines reflowed for the reading view: joined into paragraphs and
/// headings, measured as the reader sees the page.
@Suite struct ReflowTests {
    private let page = PageGeometry(sourceSize: CGSize(width: 600, height: 800))

    /// A line at a place on the page as the reader sees it, a fragment per
    /// word, stored in source space through `geometry` as real layouts are.
    private func line(_ text: String, x: Double, y: Double, width: Double = 480, height: Double = 12,
                      origin: PageTextLayout.Origin = .embedded, on geometry: PageGeometry? = nil) -> PageTextLayout.Line {
        let geometry = geometry ?? page
        let words = text.split(separator: " ").map(String.init)
        let step = width / Double(max(words.count, 1))
        let fragments = words.enumerated().map { index, word -> PageTextLayout.Fragment in
            let onPage = CGRect(x: x + Double(index) * step, y: y, width: step * 0.9, height: height)
            let source = onPage.applying(geometry.pageToSource)
            let size = geometry.sourceSize
            return PageTextLayout.Fragment(text: word, box: NormalizedRect(
                x: source.minX / size.width, y: source.minY / size.height,
                width: source.width / size.width, height: source.height / size.height),
                spaceAfter: index < words.count - 1)
        }
        return PageTextLayout.Line(fragments: fragments, origin: origin)
    }

    private func blocks(_ lines: [PageTextLayout.Line], on geometry: PageGeometry? = nil) -> [ReflowBlock] {
        Reflow.blocks(from: PageTextLayout(lines: lines), geometry: geometry ?? page)
    }

    @Test func linesOfOneParagraphRunTogetherAndAGapStartsTheNext() {
        let result = blocks([
            line("The first line of the", x: 60, y: 100),
            line("paragraph goes on here", x: 60, y: 115),
            line("and ends.", x: 60, y: 130, width: 120),
            line("A second paragraph after", x: 60, y: 160),
            line("a gap.", x: 60, y: 175, width: 80),
        ])
        #expect(result == [.paragraph("The first line of the paragraph goes on here and ends."),
                           .paragraph("A second paragraph after a gap.")])
    }

    @Test func aWordBrokenByAHyphenIsJoinedWhole() {
        let result = blocks([line("This docu-", x: 60, y: 100), line("ment is whole", x: 60, y: 115)])
        #expect(result == [.paragraph("This document is whole")])
        // A hyphen that belongs to the words stays.
        #expect(blocks([line("well-", x: 60, y: 100), line("Known", x: 60, y: 115)]) == [.paragraph("well- Known")])
    }

    @Test func anIndentedFirstLineStartsAParagraph() {
        let result = blocks([
            line("One line of the first", x: 60, y: 100),
            line("and more of it", x: 60, y: 115),
            line("Indented, a new one", x: 90, y: 130, width: 450),
            line("carries on here", x: 60, y: 145),
        ])
        #expect(result == [.paragraph("One line of the first and more of it"),
                           .paragraph("Indented, a new one carries on here")])
    }

    @Test func aShortLineEndingASentenceEndsItsParagraph() {
        let result = blocks([
            line("A full line of words here", x: 60, y: 100),
            line("and the end.", x: 60, y: 115, width: 150),
            line("Next paragraph without a gap", x: 60, y: 130),
        ])
        #expect(result == [.paragraph("A full line of words here and the end."),
                           .paragraph("Next paragraph without a gap")])
    }

    @Test func theNextColumnStartsAParagraph() {
        let result = blocks([
            line("Left column first", x: 40, y: 100, width: 240),
            line("left column second", x: 40, y: 115, width: 240),
            line("Right column first", x: 320, y: 100, width: 240),
            line("right column second", x: 320, y: 115, width: 240),
        ])
        #expect(result == [.paragraph("Left column first left column second"),
                           .paragraph("Right column first right column second")])
    }

    @Test func aShortTallLineIsAHeadingAndATwoLineHeadingIsOne() {
        let result = blocks([
            line("Introduction to the", x: 60, y: 60, width: 300, height: 24),
            line("subject", x: 60, y: 86, width: 120, height: 24),
            line("Body text runs here", x: 60, y: 130),
            line("and on.", x: 60, y: 145, width: 90),
        ])
        #expect(result == [.heading("Introduction to the subject"), .paragraph("Body text runs here and on.")])
    }

    @Test func pageNumbersInTheTopAndFootBandsAreLeftOutAndNothingElse() {
        let result = blocks([
            line("Page 3 of 9", x: 260, y: 20, width: 80),
            line("Words on the page", x: 60, y: 100),
            line("12", x: 290, y: 400, width: 20),
            line("Total: 12", x: 60, y: 770, width: 80),
            line("- 12 -", x: 290, y: 780, width: 30),
        ])
        #expect(result.map(\.text) == ["Words on the page", "12", "Total: 12"])
        #expect(Reflow.isPageNumber("Página 3 de 9") && Reflow.isPageNumber("12 / 40") && !Reflow.isPageNumber("3 apples"))
    }

    /// The same page turned a quarter: its lines run sideways in the source,
    /// and still read as the same paragraphs.
    @Test(arguments: QuarterTurns.allCases) func aTurnedPageReadsTheSame(_ rotation: QuarterTurns) {
        let turned = PageGeometry(sourceSize: CGSize(width: 800, height: 600), rotation: rotation)
        let width = Double(turned.pageSize.width) - 120
        let result = blocks([
            line("The first line of the", x: 60, y: 100, width: width, on: turned),
            line("paragraph goes on", x: 60, y: 115, width: width, on: turned),
            line("A second one after a gap", x: 60, y: 150, width: width, on: turned),
        ], on: turned)
        #expect(result == [.paragraph("The first line of the paragraph goes on"),
                           .paragraph("A second one after a gap")])
    }

    /// A notebook: typed and handwritten lines read down the page, and words
    /// of different origins are never run together.
    @Test func typedAndHandwrittenLinesReadDownThePage() {
        let result = blocks([
            line("first written line", x: 60, y: 200, origin: .handwritten),
            line("second written line", x: 60, y: 215, origin: .handwritten),
            line("Typed title above", x: 60, y: 120, origin: .typed),
        ])
        #expect(result == [.paragraph("Typed title above"), .paragraph("first written line second written line")])
        #expect(blocks([]) == [])
    }
}
