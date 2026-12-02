import CoreGraphics
import Foundation
import Observation
import PaperNestCore
import PaperNestRender
import PaperNestStore

/// What Find & Redact can look for besides typed words: Acrobat's patterns.
enum RedactionPattern: String, CaseIterable, Identifiable, Sendable {
    case emailAddresses, phoneNumbers, dates, cardNumbers, socialSecurityNumbers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .emailAddresses: L10n.findRedactEmails
        case .phoneNumbers: L10n.findRedactPhones
        case .dates: L10n.findRedactDates
        case .cardNumbers: L10n.findRedactCards
        case .socialSecurityNumbers: L10n.findRedactSocialSecurity
        }
    }
}

/// Where on a page a word, a phrase or a pattern occurs, as the areas to
/// paint over.
enum RedactionFinder {
    struct Match: Hashable, Sendable {
        /// A range of the page's search text (`PageSearchText.folded`).
        let range: Range<Int>
        /// The words matched, as find reads them (accents and case folded).
        let text: String
        /// One area per line the match touches, a little larger than the
        /// letters so nothing of them is left at the edges.
        let areas: [NormalizedRect]
    }

    /// How far past its letters an area reaches, in points of the page.
    static let margin: CGFloat = 1.5

    /// The matches on a page whose words and boxes are `layout`, in reading
    /// order. A word inside a pattern's match is not counted twice: matches
    /// that overlap become one.
    static func matches(in layout: PageTextLayout, query: String, options: PageSearchOptions,
                        patterns: Set<RedactionPattern>, sourceSize: CGSize) -> [Match] {
        let search = layout.searchText
        guard !search.isEmpty else { return [] }
        var ranges: [Range<Int>] = []
        if let query = PageSearchQuery(query) {
            ranges += search.ranges(of: query, options: options)
        }
        ranges += patternRanges(in: search.folded, patterns: patterns)
        let merged = merge(ranges)
        guard !merged.isEmpty else { return [] }
        let boxes = layout.boxes(for: merged)
        let text = search.folded as NSString
        return zip(merged, boxes).compactMap { range, boxes in
            guard !boxes.isEmpty else { return nil }
            return Match(range: range, text: text.substring(with: NSRange(location: range.lowerBound, length: range.count)),
                         areas: boxes.map { padded($0, sourceSize: sourceSize) })
        }
    }

    /// Where `patterns` occur in `text`, as UTF-16 ranges.
    ///
    /// - Email addresses, phone numbers and dates as the system's data
    ///   detector finds them; a date only when it has a figure in it, so
    ///   "Friday" or "tomorrow" is left.
    /// - Card numbers: 13 to 19 digits, in groups or not, whose check digit
    ///   is right (Luhn), as every payment card's is; an order number of the
    ///   same length almost never is.
    /// - US Social Security numbers: three, two and four digits apart, never
    ///   issued with 000, 666 or 900 to 999 first, 00 second or 0000 last.
    static func patternRanges(in text: String, patterns: Set<RedactionPattern>) -> [Range<Int>] {
        guard !patterns.isEmpty else { return [] }
        let string = text as NSString
        let whole = NSRange(location: 0, length: string.length)
        var ranges: [Range<Int>] = []
        var types: NSTextCheckingResult.CheckingType = []
        if patterns.contains(.emailAddresses) { types.insert(.link) }
        if patterns.contains(.phoneNumbers) { types.insert(.phoneNumber) }
        if patterns.contains(.dates) { types.insert(.date) }
        if !types.isEmpty, let detector = try? NSDataDetector(types: types.rawValue) {
            ranges += detector.matches(in: text, options: [], range: whole).compactMap { result in
                switch result.resultType {
                case .phoneNumber where patterns.contains(.phoneNumbers):
                    break
                case .link where patterns.contains(.emailAddresses) && result.url?.scheme == "mailto":
                    break
                case .date where patterns.contains(.dates)
                    && string.substring(with: result.range).contains(where: \.isNumber):
                    break
                default:
                    return nil
                }
                return result.range.location..<(result.range.location + result.range.length)
            }
        }
        func matches(_ pattern: String, keep: (String) -> Bool) -> [Range<Int>] {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
            return expression.matches(in: text, range: whole).compactMap { result in
                keep(string.substring(with: result.range)) ? result.range.location..<(result.range.location + result.range.length) : nil
            }
        }
        if patterns.contains(.cardNumbers),
           let expression = try? NSRegularExpression(pattern: #"(?<![0-9])[0-9](?:[ -]?[0-9]){12,}(?![0-9])"#) {
            // A run of digit groups may hold a card number beside other
            // figures ("Ref 12 4111 1111 1111 1111"): the longest run of
            // whole groups in it that is one.
            for result in expression.matches(in: text, range: whole) {
                if let card = cardRange(in: string.substring(with: result.range)) {
                    ranges.append((result.range.location + card.lowerBound)..<(result.range.location + card.upperBound))
                }
            }
        }
        if patterns.contains(.socialSecurityNumbers) {
            ranges += matches(#"(?<![0-9-])([0-9]{3})([- ])([0-9]{2})\2([0-9]{4})(?![0-9-])"#) { isSocialSecurityNumber($0) }
        }
        return ranges
    }

    /// Within `candidate` (ASCII digits, spaces and hyphens), the longest run
    /// of whole digit groups that is a card number, as character offsets.
    static func cardRange(in candidate: String) -> Range<Int>? {
        let characters = Array(candidate)
        var groups: [Range<Int>] = []
        var start: Int?
        for (index, character) in characters.enumerated() {
            if character.isASCII, character.isNumber {
                if start == nil { start = index }
            } else if let first = start {
                groups.append(first..<index)
                start = nil
            }
        }
        if let first = start { groups.append(first..<characters.count) }
        var best: Range<Int>?
        for i in groups.indices {
            for j in i..<groups.count {
                let range = groups[i].lowerBound..<groups[j].upperBound
                guard range.count > (best?.count ?? 0), isCardNumber(String(characters[range])) else { continue }
                best = range
            }
        }
        return best
    }

    /// 13 to 19 digits, separators aside, whose last is the Luhn check digit.
    static func isCardNumber(_ candidate: String) -> Bool {
        let digits = candidate.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { total, pair in
            let (index, digit) = pair
            guard index % 2 == 1 else { return total + digit }
            let doubled = digit * 2
            return total + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }

    /// A number the US Social Security Administration could have issued.
    static func isSocialSecurityNumber(_ candidate: String) -> Bool {
        let groups = candidate.split(whereSeparator: { $0 == "-" || $0 == " " }).map(String.init)
        guard groups.count == 3, let area = Int(groups[0]), let group = Int(groups[1]), let serial = Int(groups[2]) else {
            return false
        }
        return area != 0 && area != 666 && area < 900 && group != 0 && serial != 0
    }

    /// Sorted, with overlapping or touching ranges joined.
    static func merge(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var merged: [Range<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) where !range.isEmpty {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// `box` grown by `margin` points on every side, kept on the page.
    static func padded(_ box: NormalizedRect, sourceSize: CGSize) -> NormalizedRect {
        let dx = sourceSize.width > 0 ? Double(margin / sourceSize.width) : 0
        let dy = sourceSize.height > 0 ? Double(margin / sourceSize.height) : 0
        let x = max(0, box.x - dx), y = max(0, box.y - dy)
        let maxX = min(1, box.x + box.width + dx), maxY = min(1, box.y + box.height + dy)
        return .exact(x: x, y: y, width: maxX - x, height: maxY - y)
    }
}

/// Find & Redact: look through every page for words or patterns, choose the
/// pages, apply. The redaction itself is the one-page engine
/// (`PageRedactor`), page by page.
@MainActor @Observable
final class FindRedactModel {
    struct PageResult: Identifiable, Equatable {
        let page: Page
        /// 1-based, in the document.
        let number: Int
        let matches: [RedactionFinder.Match]
        var isChosen = true
        var id: PageID { page.id }
        var areas: [NormalizedRect] { matches.flatMap(\.areas) }
    }

    enum Phase: Equatable {
        case editing
        case searching(done: Int, of: Int)
        case results
        case applying(done: Int, of: Int)
        /// Redacted; `shared` pages' originals are still in the library.
        case finished(redacted: Int, shared: Int)
        case failed(String)
    }

    var query = ""
    var matchCase = false
    var wholeWords = false
    var patterns: Set<RedactionPattern> = []
    var removeMarks = true
    private(set) var phase: Phase = .editing
    var results: [PageResult] = []
    /// No page has any text to look in: scans nobody has run recognition on.
    private(set) var noText = false

    let document: DocumentModel

    init(document: DocumentModel) {
        self.document = document
    }

    var canSearch: Bool { (PageSearchQuery(query) != nil || !patterns.isEmpty) && !isBusy }
    var isBusy: Bool {
        switch phase {
        case .searching, .applying: true
        default: false
        }
    }
    var matchCount: Int { results.reduce(0) { $0 + $1.matches.count } }
    var chosen: [PageResult] { results.filter(\.isChosen) }

    /// A chosen page shares its original with a page of this document that
    /// is not being redacted — every page of a PDF shares one file — so the
    /// original, words and all, stays in the library after applying. Said
    /// before applying, as the one-page review says it; afterwards the
    /// engine's own answer (`RedactionOutcome.originalStillInLibrary`) is
    /// what the finished screen reports, which also counts other documents
    /// and saved templates.
    var keepsOriginalInLibrary: Bool {
        let chosenIDs = Set(chosen.map(\.page.id))
        let chosenAssets = Set(chosen.compactMap(\.page.content.assetID))
        return document.pages.contains { page in
            !chosenIDs.contains(page.id) && page.content.assetID.map(chosenAssets.contains) == true
        }
    }

    func search() async {
        guard canSearch, let renderer = document.session.environment?.renderer else { return }
        let pages = document.pages
        var options: PageSearchOptions = []
        if matchCase { options.insert(.matchCase) }
        if wholeWords { options.insert(.wholeWords) }
        var found: [PageResult] = []
        var anyText = false
        for (index, page) in pages.enumerated() {
            phase = .searching(done: index, of: pages.count)
            guard let layout = try? await renderer.textLayout(for: page) else { continue }
            if !layout.isEmpty { anyText = true }
            let matches = RedactionFinder.matches(in: layout, query: query, options: options,
                                                  patterns: patterns, sourceSize: page.sourceSize)
            if !matches.isEmpty { found.append(PageResult(page: page, number: index + 1, matches: matches)) }
        }
        results = found
        noText = !anyText
        phase = .results
    }

    /// The page as it would be written, for Preview.
    func preview(_ result: PageResult) async -> Data? {
        guard let renderer = document.session.environment?.renderer else { return nil }
        return try? await PageRedaction.redactedPNG(for: result.page, rectangles: result.areas, renderer: renderer)
    }

    func apply(undoManager: UndoManager?) async {
        let pages = chosen.map { ($0.page, $0.areas) }
        guard !pages.isEmpty else { return }
        phase = .applying(done: 0, of: pages.count)
        do {
            let outcomes = try await document.redactPages(pages, removingMarks: removeMarks, undoManager: undoManager) { done in
                self.phase = .applying(done: done, of: pages.count)
            }
            phase = .finished(redacted: outcomes.count, shared: outcomes.filter(\.originalStillInLibrary).count)
        } catch RedactionError.restrictedByAuthor {
            phase = .failed(L10n.redactRestricted)
        } catch {
            phase = .failed(L10n.findRedactFailed)
        }
    }

    /// Back to the words, the results kept until the next search.
    func edit() { phase = .editing }
}
