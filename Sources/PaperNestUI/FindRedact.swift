import CoreGraphics
import Foundation
import Observation
import PaperNestCore
import PaperNestRender
import PaperNestStore

/// What Find & Redact can look for besides typed words.
enum RedactionPattern: String, CaseIterable, Identifiable, Sendable {
    case emailAddresses, phoneNumbers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .emailAddresses: L10n.findRedactEmails
        case .phoneNumbers: L10n.findRedactPhones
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
    static func patternRanges(in text: String, patterns: Set<RedactionPattern>) -> [Range<Int>] {
        guard !patterns.isEmpty else { return [] }
        var types: NSTextCheckingResult.CheckingType = []
        if patterns.contains(.emailAddresses) { types.insert(.link) }
        if patterns.contains(.phoneNumbers) { types.insert(.phoneNumber) }
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        return detector.matches(in: text, options: [], range: whole).compactMap { result in
            switch result.resultType {
            case .phoneNumber where patterns.contains(.phoneNumbers):
                break
            case .link where patterns.contains(.emailAddresses) && result.url?.scheme == "mailto":
                break
            default:
                return nil
            }
            return result.range.location..<(result.range.location + result.range.length)
        }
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
