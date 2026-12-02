import Foundation
import Testing
@testable import PaperTackCore

/// Where a tall page is cut into paper pages: between lines of text, before
/// a picture that fits on the next page, through one only when it is taller
/// than a page, and always forward.
@Suite struct PageBreaksTests {
    /// Lines `height` tall, `gap` apart, from `top`.
    private func lines(_ count: Int, height: Double = 20, gap: Double = 4, from top: Double = 0) -> [ClosedRange<Double>] {
        (0..<count).map { index in
            let lineTop = top + Double(index) * (height + gap)
            return lineTop...(lineTop + height)
        }
    }

    private func splits(_ y: Double, _ spans: [ClosedRange<Double>], padding: Double = 1.5) -> Bool {
        spans.contains { $0.lowerBound - padding < y && y < $0.upperBound + padding }
    }

    @Test func shortContentIsOnePage() {
        #expect(PageBreaks.starts(contentHeight: 500, pageHeight: 1000, lines: lines(20), blocks: []) == [0])
        #expect(PageBreaks.starts(contentHeight: 1000, pageHeight: 1000, lines: [], blocks: []) == [0])
        #expect(PageBreaks.starts(contentHeight: 0, pageHeight: 1000, lines: [], blocks: []) == [0])
        #expect(PageBreaks.starts(contentHeight: 500, pageHeight: 0, lines: [], blocks: []) == [0])
    }

    @Test func pagesOfTextEndBetweenLinesAndAreFull() throws {
        let text = lines(200)
        let height = try #require(text.last).upperBound
        let starts = PageBreaks.starts(contentHeight: height, pageHeight: 1000, lines: text, blocks: [])
        #expect(starts.first == 0)
        for (start, next) in zip(starts, starts.dropFirst()) {
            #expect(!splits(next, text), "a line is cut at \(next)")
            #expect(next - start <= 1000, "a page holds more than a page")
            #expect(next - start > 1000 - 24 - 3, "a page ends early: \(start) to \(next)")
        }
        let last = try #require(starts.last)
        #expect(height - last <= 1000)
        #expect(starts.count == Int((height / 990).rounded(.up)), "\(starts.count) pages")
    }

    /// A picture that would straddle the cut goes to the next page whole,
    /// and the page after it carries on with the text.
    @Test func aPictureThatFitsMovesToTheNextPage() {
        let before = lines(30)                                   // to 716
        let picture = 740.0...1340.0                             // 600 tall, across the cut at 1000
        let after = lines(30, from: 1364)
        let starts = PageBreaks.starts(contentHeight: 2080, pageHeight: 1000, lines: before + after, blocks: [picture])
        #expect(starts.count >= 3)
        #expect(starts[1] <= picture.lowerBound && starts[1] > before.last!.upperBound, "\(starts)")
        #expect(starts[2] >= picture.upperBound || starts.count == 3, "the picture was cut: \(starts)")
        for start in starts.dropFirst() {
            #expect(!splits(start, before + after))
            #expect(!splits(start, [picture]), "the picture was cut at \(start)")
        }
    }

    /// Taller than a page: it has to be cut, but text around it is not.
    @Test func aPictureTallerThanAPageIsCutButNotTheText() {
        let text = lines(10)                                     // to 236
        let picture = 260.0...2760.0
        let starts = PageBreaks.starts(contentHeight: 2800, pageHeight: 1000, lines: text, blocks: [picture])
        #expect(starts.count == 4, "\(starts)")
        #expect(starts[1] == 260 - 1.5 || starts[1] == 236 + 1.5, "the page did not end before the picture: \(starts)")
        for start in starts.dropFirst() { #expect(!splits(start, text)) }
    }

    /// Two columns whose lines are staggered leave no clean gap: each cut
    /// goes through one line, never two.
    @Test func staggeredColumnsCutOneLineAtMost() {
        let left = lines(100, height: 20, gap: 0)
        let right = lines(100, height: 20, gap: 0, from: 10)
        let starts = PageBreaks.starts(contentHeight: 2010, pageHeight: 700, lines: left + right, blocks: [])
        #expect(starts.count >= 3)
        for start in starts.dropFirst() {
            let cut = (left + right).count { $0.lowerBound - 1.5 < start && start < $0.upperBound + 1.5 }
            #expect(cut <= 2, "\(cut) lines cut at \(start)")
        }
        for (start, next) in zip(starts, starts.dropFirst()) { #expect(next > start) }
    }

    /// One line taller than a page cannot stop the pages moving on.
    @Test func itAlwaysMovesForward() {
        let starts = PageBreaks.starts(contentHeight: 5000, pageHeight: 1000, lines: [0...5000], blocks: [])
        #expect(starts == [0, 1000, 2000, 3000, 4000])
    }
}
