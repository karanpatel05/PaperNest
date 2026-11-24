import CoreGraphics
import Foundation

/// One block of a page's text as the reading view shows it: a heading, or a
/// paragraph of running text with its line breaks taken out.
public enum ReflowBlock: Hashable, Sendable {
    case heading(String)
    case paragraph(String)

    public var text: String {
        switch self {
        case .heading(let text), .paragraph(let text): text
        }
    }
}

/// A page's words reflowed: its lines joined into paragraphs and headings,
/// so they can be read at any width and any size, as Acrobat's reflow does.
///
/// Everything is measured **as the reader sees the page** — crop and turn
/// applied through `PageGeometry` — because a line's box is stored in the
/// upright, uncropped source, where the lines of a turned page run sideways.
///
/// The rules are deliberately few, and each errs towards keeping the page's
/// own words as they are:
/// - Lines from the page's own text (the PDF's, or recognition's) keep the
///   order they came in; typed boxes and handwriting, which have no order of
///   their own, follow in order down the page. Words of different origins are
///   never run together.
/// - A new paragraph starts after a gap, at an indented first line, after a
///   short line that ends a sentence, and where the text jumps back up the
///   page (the next column).
/// - A short line much taller than the page's usual line is a heading.
/// - A word broken by a hyphen at a line's end is joined whole.
/// - A line that is only a page number ("12", "Page 3 of 9") in the band along
///   the top or the foot of the page is left out. Anything else is kept.
public enum Reflow {
    /// The share of the page's height, at the top and at the foot, where a
    /// line that is only a page number is taken to be one.
    static let marginBand = 0.08

    public static func blocks(from layout: PageTextLayout, geometry: PageGeometry) -> [ReflowBlock] {
        let lines = ordered(placed(layout, geometry: geometry), pageHeight: geometry.pageSize.height)
        guard !lines.isEmpty else { return [] }
        let heights = lines.map(\.rect.height).filter { $0 > 0 }.sorted()
        // The page's usual line: the lower median, so a few tall headings on
        // a short page do not count as the usual line themselves.
        let usual = heights.isEmpty ? 12 : heights[(heights.count - 1) / 2]

        var blocks: [ReflowBlock] = []
        var paragraph: [PlacedLine] = []
        var text = ""
        var headingLine: PlacedLine?

        func flush() {
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraph = []; text = ""
        }

        for line in lines {
            if isHeading(line, usual: usual) {
                flush()
                // A heading set on two lines is one heading.
                if let previous = headingLine, case .heading(let words)? = blocks.last,
                   line.origin == previous.origin, line.rect.minY - previous.rect.maxY < usual {
                    blocks[blocks.count - 1] = .heading(join(words, line.text))
                } else {
                    blocks.append(.heading(line.text))
                }
                headingLine = line
                continue
            }
            headingLine = nil
            if let previous = paragraph.last, startsParagraph(line, after: previous, in: paragraph, usual: usual) {
                flush()
            }
            text = text.isEmpty ? line.text : join(text, line.text)
            paragraph.append(line)
        }
        flush()
        return blocks
    }

    // MARK: Lines as the reader sees them

    struct PlacedLine {
        var text: String
        /// In page points, y down.
        var rect: CGRect
        var origin: PageTextLayout.Origin
    }

    static func placed(_ layout: PageTextLayout, geometry: PageGeometry) -> [PlacedLine] {
        let size = geometry.sourceSize
        return layout.lines.compactMap { line in
            var text = ""
            var box = CGRect.null
            for (index, fragment) in line.fragments.enumerated() {
                text += fragment.text
                if fragment.spaceAfter, index < line.fragments.count - 1 { text += " " }
                box = box.union(fragment.box.denormalized(in: size))
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !box.isNull else { return nil }
            return PlacedLine(text: trimmed, rect: box.applying(geometry.sourceToPage), origin: line.origin)
        }
    }

    /// The page's own text in its own order, then typed and handwritten
    /// lines down the page; page numbers in the top and foot bands left out.
    static func ordered(_ lines: [PlacedLine], pageHeight: CGFloat) -> [PlacedLine] {
        let own = lines.filter { $0.origin == .embedded || $0.origin == .recognized }
        let added = lines.filter { $0.origin == .typed || $0.origin == .handwritten }
            .sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
        return (own + added).filter { line in
            let inBand = line.rect.midY < pageHeight * marginBand || line.rect.midY > pageHeight * (1 - marginBand)
            return !(inBand && isPageNumber(line.text))
        }
    }

    /// "12", "- 12 -", "Page 12", "Página 3 de 9", "12 / 40": a page number
    /// and nothing else.
    static func isPageNumber(_ text: String) -> Bool {
        let pattern = #"^[\W_]*((page|pagina|página|p\.)\s*)?\d{1,4}(\s*(of|de|sur|/)\s*\d{1,4})?[\W_]*$"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isHeading(_ line: PlacedLine, usual: CGFloat) -> Bool {
        let words = line.text.split(whereSeparator: \.isWhitespace).count
        return line.rect.height >= usual * 1.35 && words <= 14 && !line.text.hasSuffix(".")
    }

    static func startsParagraph(_ line: PlacedLine, after previous: PlacedLine, in paragraph: [PlacedLine],
                                usual: CGFloat) -> Bool {
        if line.origin != previous.origin { return true }
        // A gap between the lines, or a jump back up the page to a new column.
        if line.rect.minY - previous.rect.maxY > usual * 0.8 { return true }
        if line.rect.minY < previous.rect.minY - usual * 0.5 { return true }
        // An indented first line.
        if line.rect.minX - previous.rect.minX > usual * 1.5 { return true }
        // A line that stops well short of the others and ends a sentence.
        let left = paragraph.map(\.rect.minX).min() ?? previous.rect.minX
        let right = paragraph.map(\.rect.maxX).max() ?? previous.rect.maxX
        if paragraph.count > 1 || right > previous.rect.maxX {
            let width = max(right - left, 1)
            if previous.rect.maxX < right - width * 0.25, ReadAloudScript.endsASentence(previous.text) { return true }
        }
        return false
    }

    /// Two lines of one paragraph: a hyphen that splits a word goes.
    static func join(_ text: String, _ next: String) -> String {
        if ReadAloudScript.splitsAWord(endingWith: text, nextLineStartsWith: next) {
            return String(text.dropLast()) + next
        }
        return text + " " + next
    }
}
