import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// Comments pinned to a spot, written into an exported PDF as notes at that
/// spot, read back from the written file: on the untouched page, a turned
/// page, a cropped page, a page fitted on other paper and under a password.
/// Comments of the whole page still go down the corner column.
@Suite struct PlacedNoteExportTests {
    private func notes(on page: PDFPage?) -> [PDFAnnotation] {
        (page?.annotations ?? []).filter { $0.type == "Text" }
    }

    private func export(_ fixture: ExportFixture, _ pages: [Page], password: String? = nil,
                        paper: PaperSize = .original) async throws -> ExportOutput {
        var options = ExportOptions(format: .pdf, paperSize: paper)
        options.includesComments = true
        return try await fixture.exporter.export(itemName: "Doc", pages: pages, options: options, password: password)
    }

    private func pin(_ text: String, at spot: CommentSpot, on page: Page, _ fixture: ExportFixture) async throws {
        _ = try await fixture.store.setPageComment(on: page.id, replacing: nil, text: text, spot: spot)
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    private func near(_ a: CGPoint, _ b: CGPoint, within tolerance: CGFloat = 0.5) -> Bool {
        abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance
    }

    /// The untouched page: the note's centre is the spot, in PDF space (y up).
    @Test func aPinnedNoteSitsOnItsSpot() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Invoice"])
        try await pin("Sign here", at: CommentSpot(x: 100, y: 150), on: pages[0], fixture)
        let output = try await export(fixture, pages)
        defer { output.removeTemporaryFiles() }
        let page = try #require(PDFDocument(url: output.files[0])?.page(at: 0))
        let note = try #require(notes(on: page).first)
        #expect(note.contents == "Sign here")
        #expect(near(center(note.bounds), CGPoint(x: 100, y: 792 - 150)), "\(note.bounds)")
    }

    /// Turned a quarter clockwise: the spot goes where the reader sees it on
    /// the turned page.
    @Test func onATurnedPageTheNoteTurnsWithIt() async throws {
        let fixture = try ExportFixture()
        let (_, imported) = try await fixture.importPDF(["Turned"])
        let page = try await fixture.store.updateTransform(imported[0].id, to: PageTransform(rotation: .clockwise90))
        try await pin("Here", at: CommentSpot(x: 100, y: 150), on: page, fixture)
        let output = try await export(fixture, [page])
        defer { output.removeTemporaryFiles() }
        let written = try #require(PDFDocument(url: output.files[0])?.page(at: 0))
        let box = written.bounds(for: .cropBox)
        let note = try #require(notes(on: written).first)
        // Source (100, 150) on a 612 × 792 page turned clockwise is (642, 100)
        // on the 792 × 612 page as shown, y down; 612 − 100 = 512 up.
        #expect(near(center(note.bounds), CGPoint(x: box.minX + 642, y: box.minY + 512)), "\(note.bounds) in \(box)")
    }

    @Test func onACroppedPageTheNoteFollowsTheCrop() async throws {
        let fixture = try ExportFixture()
        let (_, imported) = try await fixture.importPDF(["Cropped"])
        let crop = NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let page = try await fixture.store.updateTransform(imported[0].id, to: PageTransform(crop: crop))
        try await pin("Inside", at: CommentSpot(x: 200, y: 300), on: page, fixture)
        // Cropped away afterwards: kept on the page, not lost off its edge.
        try await pin("Outside", at: CommentSpot(x: 10, y: 10), on: page, fixture)
        let output = try await export(fixture, [page])
        defer { output.removeTemporaryFiles() }
        let written = try #require(PDFDocument(url: output.files[0])?.page(at: 0))
        let box = written.bounds(for: .cropBox)
        let byText = Dictionary(uniqueKeysWithValues: notes(on: written).compactMap { n in n.contents.map { ($0, n) } })
        // The crop is (153, 198) to (459, 594): (200, 300) is (47, 102) on the
        // page as shown, 306 × 396; 396 − 102 = 294 up.
        let inside = try #require(byText["Inside"])
        #expect(near(center(inside.bounds), CGPoint(x: box.minX + 47, y: box.minY + 294)), "\(inside.bounds) in \(box)")
        let outside = try #require(byText["Outside"])
        #expect(box.contains(outside.bounds), "\(outside.bounds) is off the page \(box)")
    }

    /// A wide page fitted on portrait Letter: the spot is on the page as it
    /// sits on the paper, not in the empty band beside it.
    @Test func onOtherPaperTheNoteStaysOnThePage() async throws {
        let fixture = try ExportFixture()
        let size = CGSize(width: 800, height: 300)
        let (_, pages) = try await fixture.importPDF(["Wide"], size: size)
        try await pin("Here", at: CommentSpot(x: 400, y: 150), on: pages[0], fixture)
        let output = try await export(fixture, pages, paper: .usLetter)
        defer { output.removeTemporaryFiles() }
        let written = try #require(PDFDocument(url: output.files[0])?.page(at: 0))
        let note = try #require(notes(on: written).first)
        let layout = PaperLayout(pageSize: size, paper: .usLetter)
        let onPaper = CGPoint(x: 400, y: 150).applying(layout.pageToPaper(pageSize: size))
        #expect(near(center(note.bounds), CGPoint(x: onPaper.x, y: layout.paperSize.height - onPaper.y)), "\(note.bounds)")
    }

    @Test func aPinnedNoteSurvivesAPassword() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Secret"])
        try await pin("Behind the lock", at: CommentSpot(x: 300, y: 400), on: pages[0], fixture)
        let output = try await export(fixture, pages, password: "open-sesame")
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        #expect(pdf.isLocked)
        #expect(pdf.unlock(withPassword: "open-sesame"))
        let note = try #require(notes(on: pdf.page(at: 0)).first)
        #expect(note.contents == "Behind the lock")
        #expect(near(center(note.bounds), CGPoint(x: 300, y: 792 - 400)))
    }

    /// Pinned and whole-page comments on one page: each kind where it belongs.
    @Test func pinnedAndWholePageCommentsTogether() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Both"])
        _ = try await fixture.store.setPageComment(on: pages[0].id, replacing: nil, text: "About the whole page")
        try await pin("Right here", at: CommentSpot(x: 500, y: 700), on: pages[0], fixture)
        _ = try await fixture.store.setPageComment(on: pages[0].id, replacing: nil, text: "Another general one")
        let output = try await export(fixture, pages)
        defer { output.removeTemporaryFiles() }
        let written = try #require(PDFDocument(url: output.files[0])?.page(at: 0))
        let byText = Dictionary(uniqueKeysWithValues: notes(on: written).compactMap { n in n.contents.map { ($0, n) } })
        #expect(byText.count == 3)
        #expect(near(center(try #require(byText["Right here"]).bounds), CGPoint(x: 500, y: 792 - 700)))
        let column = [try #require(byText["About the whole page"]).bounds, try #require(byText["Another general one"]).bounds]
        #expect(column.allSatisfy { $0.minX < 40 && $0.maxY > 792 - 80 }, "the column is in the top-left corner: \(column)")
        #expect(!column[0].intersects(column[1]))
    }

    @Test func placementOnThePaper() {
        let layout = PaperLayout(pageSize: CGSize(width: 600, height: 800), paper: .original)
        #expect(PDFComments.placedRect(at: CGPoint(x: 300, y: 400), layout: layout) == CGRect(x: 288, y: 388, width: 24, height: 24))
        // A spot at the very edge keeps the whole icon on the page.
        #expect(PDFComments.placedRect(at: CGPoint(x: 600, y: 0), layout: layout) == CGRect(x: 576, y: 0, width: 24, height: 24))
        let rects = PDFComments.rects(for: [.init(text: "a", center: nil), .init(text: "b", center: CGPoint(x: 300, y: 400)),
                                            .init(text: "c", center: nil)], layout: layout)
        #expect(rects[1] == CGRect(x: 288, y: 388, width: 24, height: 24))
        #expect(rects[0] == PDFComments.noteRects(count: 2, layout: layout)[0])
        #expect(rects[2] == PDFComments.noteRects(count: 2, layout: layout)[1])
    }
}
