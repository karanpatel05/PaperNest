import Foundation

/// Where one tall page of content is cut into paper pages, so that no line
/// of text is split if it can be helped, nor a picture.
///
/// Each page holds at most `pageHeight` of the content. Within the last
/// four fifths of that, the cut goes where it crosses the fewest lines of
/// text, then the fewest pictures and blocks, and as late as possible among
/// equals. So a page of text ends between two lines; a picture that would
/// straddle the cut moves to the next page whole if it fits there (leaving
/// space, as print does); and only something taller than a page, or text set
/// in staggered columns, is ever cut through.
public enum PageBreaks {
    /// The start of each page, in the content's own units, the first at 0.
    /// `lines` are the text lines' top-to-bottom spans; `blocks` are the
    /// pictures' and other unbreakable boxes'. Each is widened by `padding`
    /// so a cut never grazes a letter.
    public static func starts(contentHeight: Double, pageHeight: Double,
                              lines: [ClosedRange<Double>], blocks: [ClosedRange<Double>],
                              padding: Double = 1.5) -> [Double] {
        guard contentHeight > 0, pageHeight > 0 else { return [0] }
        let lines = lines.map { ($0.lowerBound - padding)...($0.upperBound + padding) }
        let blocks = blocks.map { ($0.lowerBound - padding)...($0.upperBound + padding) }
        var starts: [Double] = [0]
        var start = 0.0
        while start + pageHeight < contentHeight {
            let limit = start + pageHeight
            let earliest = start + pageHeight / 5
            // Where a cut could fall: the limit, and every edge in reach.
            var candidates = [limit]
            for span in lines + blocks {
                for edge in [span.lowerBound, span.upperBound] where edge >= earliest && edge <= limit {
                    candidates.append(edge)
                }
            }
            let best = candidates.min { a, b in
                let (scoreA, scoreB) = (score(a, lines, blocks), score(b, lines, blocks))
                return scoreA != scoreB ? scoreA < scoreB : a > b
            } ?? limit
            // Always forward, even past a line that cannot be avoided.
            start = best > start ? best : limit
            starts.append(start)
        }
        return starts
    }

    /// How bad a cut at `y` is: lines of text it splits, then blocks.
    private static func score(_ y: Double, _ lines: [ClosedRange<Double>], _ blocks: [ClosedRange<Double>]) -> Score {
        Score(lines: lines.count { $0.lowerBound < y && y < $0.upperBound },
              blocks: blocks.count { $0.lowerBound < y && y < $0.upperBound })
    }

    private struct Score: Comparable {
        let lines: Int
        let blocks: Int
        static func < (a: Score, b: Score) -> Bool { (a.lines, a.blocks) < (b.lines, b.blocks) }
    }
}
