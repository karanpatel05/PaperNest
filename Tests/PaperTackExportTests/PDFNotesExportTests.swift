import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackExport

/// A PDF whose notes were taken in as PaperTack's own: the page no longer
/// draws the file's copies, and no export carries them twice — the file's
/// notes leave only as PaperTack's, when comments are asked for.
@Suite struct PDFNotesExportTests {
    /// One note's icon at (300, 400) in PDF space, 24 points square, and a
    /// typed box (a mark, not a note).
    private let icon = CGRect(x: 300, y: 400, width: 24, height: 24)

    private func importNoted(_ fixture: ExportFixture) async throws -> [Page] {
        let data = SyntheticDocuments.notesPDF(pages: [
            (text: "Quarterly report", notes: [
                SyntheticNote("Check the total", rect: icon, author: "Ana"),
                SyntheticNote("And the date", rect: CGRect(x: 100, y: 120, width: 24, height: 24)),
            ], freeText: "A typed box"),
            (text: "Second page", notes: [], freeText: nil),
        ])
        let item = try await fixture.importer.importItem(.data(data, name: "Report.pdf"))
        return try await fixture.store.pages(of: item.id)
    }

    private func notes(_ pdf: PDFDocument, _ index: Int) -> [PDFAnnotation] {
        (pdf.page(at: index)?.annotations ?? []).filter { $0.type == "Text" }
    }

    /// Pixels in the icon's square, in a picture of the page at one pixel a point.
    private func inked(_ image: CGImage) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        // The square, inset by two points; the bitmap's rows run from the top.
        for y in Int(792 - icon.maxY + 2)..<Int(792 - icon.minY - 2) {
            for x in Int(icon.minX + 2)..<Int(icon.maxX - 2) {
                let i = (y * width + x) * 4
                if pixels[i + 2] < 128 { count += 1 }   // yellow and dark both lack blue
            }
        }
        return count
    }

    @Test func thePageNoLongerDrawsTheFilesOwnNotes() async throws {
        let fixture = try ExportFixture()
        let page = try #require(try await importNoted(fixture).first)
        #expect(page.pdfNotesTakenIn)
        var drawn = page
        drawn.pdfNotesTakenIn = false   // as a page imported before this existed
        let before = try await fixture.exporter.renderer.renderImage(drawn, pixelsPerPoint: 1)
        let after = try await fixture.exporter.renderer.renderImage(page, pixelsPerPoint: 1)
        #expect(inked(before) > 300, "the file's note is drawn on a page whose notes were not taken in")
        #expect(inked(after) == 0, "a taken-in note is drawn once, as PaperTack's own, not by the file too")
    }

    /// An untouched document is still the file written whole, so a form would
    /// keep its fields, but without the notes; Include Comments puts each
    /// back once, as PaperTack's.
    @Test func anUntouchedExportCarriesEachNoteOnceAndOnlyWhenAsked() async throws {
        let fixture = try ExportFixture()
        let pages = try await importNoted(fixture)

        let plain = try await fixture.exporter.export(itemName: "Report", pages: pages, options: ExportOptions(format: .pdf))
        defer { plain.removeTemporaryFiles() }
        let plainPDF = try #require(PDFDocument(url: plain.files[0]))
        #expect(notes(plainPDF, 0).isEmpty, "the file's notes left out")
        #expect(plainPDF.page(at: 0)?.annotations.contains { $0.type == "FreeText" } == true, "the typed box stays")
        #expect(plainPDF.page(at: 0)?.string?.contains("Quarterly report") == true)

        var options = ExportOptions(format: .pdf)
        options.includesComments = true
        let withComments = try await fixture.exporter.export(itemName: "Report", pages: pages, options: options)
        defer { withComments.removeTemporaryFiles() }
        let commented = try #require(PDFDocument(url: withComments.files[0]))
        #expect(notes(commented, 0).compactMap(\.contents).sorted() == ["And the date", "Check the total"],
                "each note once")
        #expect(notes(commented, 1).isEmpty)
    }

    /// A page drawn again (it has ink on it) leaves the file's notes out too,
    /// and a password changes nothing about that.
    @Test func aDrawnPageAndAPasswordLeaveTheNotesOutToo() async throws {
        let fixture = try ExportFixture()
        let pages = try await importNoted(fixture)
        try await fixture.store.saveObject(PageObject(pageID: pages[0].id, zKey: "z", payload: .ink(InkStroke(
            tool: .pen, color: .black, width: 2, points: [InkPoint(x: 60, y: 60), InkPoint(x: 160, y: 80)])),
            modifiedAt: Date()))
        let current = try await fixture.store.pages(of: pages[0].itemID)
        let drawn = try await fixture.exporter.export(itemName: "Report", pages: current, options: ExportOptions(format: .pdf))
        defer { drawn.removeTemporaryFiles() }
        #expect(notes(try #require(PDFDocument(url: drawn.files[0])), 0).isEmpty)

        let locked = try await fixture.exporter.export(itemName: "Report", pages: pages, options: ExportOptions(format: .pdf),
                                                       password: "open-sesame")
        defer { locked.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: locked.files[0]))
        #expect(pdf.unlock(withPassword: "open-sesame"))
        #expect(notes(pdf, 0).isEmpty)
    }

    /// A page imported before notes were taken in still hands back the file
    /// byte for byte, notes and all, as it always did.
    @Test func aPageFromBeforeKeepsItsFileAsItWas() async throws {
        let fixture = try ExportFixture()
        let legacy = try await importNoted(fixture).map { page -> Page in
            var old = page
            old.pdfNotesTakenIn = false
            return old
        }
        let output = try await fixture.exporter.export(itemName: "Report", pages: legacy, options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        guard case .pdfPage(let asset, _) = legacy[0].content else { Issue.record("not a PDF page"); return }
        let original = try Data(contentsOf: try await fixture.store.originalURL(for: asset))
        #expect(try Data(contentsOf: output.files[0]) == original)
    }
}
