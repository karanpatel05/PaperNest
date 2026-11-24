import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestRender
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// A page whose own words were edited (`TextEdit`) leaves the app without
/// the old words anywhere in the file, with the new words as real text, and
/// with the rest of its words still there to search and copy.
@Suite struct TextEditExportTests {
    /// Replaces the line of `pages[index]` that contains `old` with `new`,
    /// the way Edit Text does.
    private func edit(_ old: String, to new: String, on page: Page, _ fixture: ExportFixture) async throws {
        let layout = try await fixture.exporter.renderer.textLayout(for: page)
        let line = try #require(layout.lines.first { line in
            line.fragments.map(\.text).joined().contains(old.replacingOccurrences(of: " ", with: ""))
        })
        let union = line.fragments.reduce(CGRect.null) { rect, f in
            rect.union(CGRect(x: f.box.x, y: f.box.y, width: f.box.width, height: f.box.height))
        }
        let box = try await fixture.exporter.renderer.textEditProposal(for: page, text: new, lineBoxes: [
            .exact(x: union.minX, y: union.minY, width: union.width, height: union.height),
        ])
        _ = try await fixture.store.placeTextEdit(box, on: page.id)
    }

    private func words(_ page: PDFPage?) -> String {
        (page?.string ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    @Test func theOldWordsAreGoneAndTheRestStaySearchable() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Keep this line\nTotal due 40"])
        try await edit("Total due 40", to: "Total due 45", on: pages[0], fixture)
        let current = try await fixture.store.pages(of: pages[0].itemID)

        let output = try await fixture.exporter.export(itemName: "Doc", pages: current, options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        let text = words(pdf.page(at: 0))
        #expect(!text.contains("40"), "the old figure is still in the file: \(text)")
        #expect(text.contains("45"), "the new figure is not text: \(text)")
        #expect(text.contains("Keep this line"), "the page's other words cannot be found: \(text)")
        let bytes = try Data(contentsOf: output.files[0])
        #expect(String(decoding: bytes, as: UTF8.self).contains("/Image"), "the edited page was not written as a picture")
    }

    @Test func pagesNobodyEditedStayAsTheyWere() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Edited page 40", "Untouched page alpha"])
        try await edit("Edited page 40", to: "Edited page 45", on: pages[0], fixture)
        let current = try await fixture.store.pages(of: pages[0].itemID)
        let output = try await fixture.exporter.export(itemName: "Doc", pages: current, options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        #expect(pdf.pageCount == 2)
        #expect(words(pdf.page(at: 1)).contains("Untouched page alpha"))
        #expect(!words(pdf.page(at: 0)).contains("40"))
    }

    @Test func aWordsOnlyExportSaysTheNewWords() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Keep this line\nTotal due 40"])
        try await edit("Total due 40", to: "Total due 45", on: pages[0], fixture)
        let current = try await fixture.store.pages(of: pages[0].itemID)
        let output = try await fixture.exporter.export(itemName: "Doc", pages: current, options: ExportOptions(format: .txt))
        defer { output.removeTemporaryFiles() }
        let text = try String(contentsOf: output.files[0], encoding: .utf8)
        #expect(text.contains("45") && !text.contains("40"), "plain text: \(text)")
        #expect(text.contains("Keep this line"))
    }

    @Test func runsBreakWhereAWordWasTakenOut() {
        let size = CGSize(width: 600, height: 800)
        func f(_ text: String, x: Double, space: Bool = true) -> PageTextLayout.Fragment {
            .init(text: text, box: .exact(x: x / 600, y: 100.0 / 800, width: 30.0 / 600, height: 12.0 / 800), spaceAfter: space)
        }
        // "Pay" and "now" sit either side of a gap where an edited word was.
        let layout = PageTextLayout(lines: [.init(fragments: [f("Pay", x: 100), f("now", x: 200, space: false)], origin: .embedded),
                                            .init(fragments: [f("Typed", x: 300)], origin: .typed)])
        let runs = Exporter.searchableRuns(of: layout, sourceSize: size, includingRecognized: false)
        #expect(runs.map(\.text) == ["Pay", "now"])
        let together = PageTextLayout(lines: [.init(fragments: [f("Pay", x: 100), f("now", x: 132, space: false)], origin: .embedded)])
        #expect(Exporter.searchableRuns(of: together, sourceSize: size, includingRecognized: false).map(\.text) == ["Pay now"])
    }
}
