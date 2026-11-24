import Foundation
import PDFKit
import PaperNestCore
import PaperNestRender

extension Exporter {
    /// Opens each distinct source PDF among `pages` once, so a hundred-page
    /// document reads its file once rather than a hundred times.
    func sourceDocuments(for pages: [Page]) async throws -> [AssetID: PDFDocument] {
        var documents: [AssetID: PDFDocument] = [:]
        for page in pages {
            guard case .pdfPage(let assetID, _) = page.content, documents[assetID] == nil else { continue }
            if let data = try await renderer.sourcePDFData(for: page) {
                documents[assetID] = PDFDocument(data: data)
            }
        }
        return documents
    }

    /// The text a page's own PDF carries, line by line.
    ///
    /// Deliberately not `LibraryStore.embeddedText`, which a text export used
    /// to read. That copy is the **search index**: normalized for matching, so
    /// it comes back as one run-on paragraph and loses exactly the structure a
    /// text or Word export exists to carry. It is also written by a background
    /// pass, so a PDF exported soon after import had no text at all and the
    /// export was refused as `noTextToExport` — for a document whose every
    /// word was sitting in the file.
    ///
    /// Reading the page's own file has neither problem, and the text is
    /// current by construction: `page.content` names the asset the page shows
    /// now, so a rescanned page cannot export words from the paper it replaced.
    ///
    /// The whole page's text is returned, including anything outside a crop.
    /// A crop is a display transform, not a redaction; that was true of the
    /// indexed copy too and is unchanged here.
    /// The lines of a page with edited words (`TextEdit`), top to bottom: its
    /// own words that are still showing and the words typed over the rest, so
    /// a words-only export says what the page now says, each edit in its
    /// place. Nil for a page with no edits, which keeps reading its own file.
    func editedTextLines(of page: Page) async throws -> [String]? {
        let objects = try await renderer.store.objects(on: page.id)
        guard objects.contains(where: { object in
            if case .text(let box) = object.payload { return !(box.covers ?? []).isEmpty }
            return false
        }) else { return nil }
        let layout = try await renderer.textLayout(for: page)
        return Self.linesInReadingOrder(layout)
    }

    /// Each line's words, ordered by where the line sits: top first, then left.
    static func linesInReadingOrder(_ layout: PageTextLayout) -> [String] {
        layout.lines.compactMap { line -> (y: Double, x: Double, text: String)? in
            let boxes = line.fragments.map(\.box).filter { $0.width > 0 || $0.height > 0 }
            guard let first = boxes.first else { return nil }
            var text = ""
            for (index, fragment) in line.fragments.enumerated() {
                text += fragment.text
                if fragment.spaceAfter, index < line.fragments.count - 1 { text += " " }
            }
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return nil }
            return (boxes.map(\.y).min() ?? first.y, boxes.map(\.x).min() ?? first.x, words)
        }
        .sorted { abs($0.y - $1.y) > 0.004 ? $0.y < $1.y : $0.x < $1.x }
        .flatMap { $0.text.components(separatedBy: .newlines) }
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    }

    static func textLines(of page: Page, in documents: [AssetID: PDFDocument]) -> [String] {
        guard case .pdfPage(let assetID, let index) = page.content,
              let text = documents[assetID]?.page(at: index)?.string else { return [] }
        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
