import CoreGraphics
import Foundation
import PDFKit
import Testing
import UniformTypeIdentifiers
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackExport

/// The archival PDF (PDF/A-2b): written so that it keeps to the rules this
/// file can check — and the check itself shown to catch an ordinary PDF and
/// a damaged archive — its words still searchable, and refused wherever an
/// archival file could not keep what was asked of it.
@Suite struct PDFArchiveTests {
    private func archive(_ fixture: ExportFixture, _ pages: [Page], name: String = "Report", password: String? = nil,
                         _ change: (inout ExportOptions) -> Void = { _ in }) async throws -> ExportOutput {
        var options = ExportOptions(format: .pdf)
        options.archival = true
        change(&options)
        return try await fixture.exporter.export(itemName: name, pages: pages, options: options, password: password)
    }

    /// A French or Spanish document's name: written into the information
    /// dictionary by CoreGraphics, read back, escaped into the XMP, and the
    /// two found to agree, or every accented name would be refused.
    @Test func aNameWithAccentsAndMarkupAgreesInBothPlaces() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Résumé"])
        let name = "Résumé d’été (año) & <notes> 合同"
        let output = try await archive(fixture, pages, name: name)
        defer { output.removeTemporaryFiles() }
        let data = try Data(contentsOf: output.files[0])
        #expect(PDFArchive.problems(in: data).isEmpty, "\(PDFArchive.problems(in: data))")
        let xml = String(decoding: data, as: UTF8.self)
        #expect(xml.contains("<rdf:li xml:lang=\"x-default\">Résumé d’été (año) &amp; &lt;notes&gt; 合同</rdf:li>"))
        #expect(PDFDocument(data: data)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == name)
    }

    @Test func anArchivalExportKeepsToTheRulesAndItsWords() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Quarterly report", "Second page"])
        // Marks of PaperTack's own on the first page: highlighter ink and a box of words.
        let ink = InkStroke(tool: .highlighter, color: RGBAColor(red: 1, green: 0.9, blue: 0), width: 12,
                            points: [InkPoint(x: 70, y: 140), InkPoint(x: 300, y: 140)])
        try await fixture.store.saveObject(PageObject(pageID: pages[0].id, zKey: "a", payload: .ink(ink), modifiedAt: Date()))
        _ = try await fixture.store.placeText("Checked by Ana", on: pages[0].id, frame: CGRect(x: 72, y: 300, width: 200, height: 30),
                                              fontSize: 14, color: .black, alignment: .leading)
        // A comment too, asked for: an archival file carries no annotations.
        _ = try await fixture.store.setPageComment(on: pages[1].id, replacing: nil, text: "Check the total")
        let refreshed = try await fixture.store.pages(of: pages[0].itemID)
        let output = try await archive(fixture, refreshed) { $0.includesComments = true }
        defer { output.removeTemporaryFiles() }
        let data = try Data(contentsOf: output.files[0])
        #expect(PDFArchive.problems(in: data).isEmpty, "\(PDFArchive.problems(in: data))")
        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount == 2)
        #expect((0..<2).allSatisfy { pdf.page(at: $0)?.annotations.isEmpty == true }, "no notes")
        #expect(pdf.page(at: 0)?.string?.contains("Quarterly report") == true, "the page's own words, searchable")
        #expect(pdf.page(at: 0)?.string?.contains("Checked by Ana") == true, "the typed words too")
        #expect(pdf.page(at: 1)?.string?.contains("Second page") == true)
        let xml = String(decoding: data, as: UTF8.self)
        #expect(xml.contains("<pdfaid:part>2</pdfaid:part>") && xml.contains("<pdfaid:conformance>B</pdfaid:conformance>"))
    }

    /// The check catches what an ordinary export is not: a PDF whose fonts
    /// are not embedded and which has no output intent or archival metadata.
    @Test func theCheckCatchesAnOrdinaryPDF() async throws {
        let fixture = try ExportFixture()
        // Written byte by byte with Helvetica named but not embedded.
        let item = try await fixture.importer.importItem(.data(SyntheticDocuments.attachmentsPDF(pages: ["Lease"], attachments: []),
                                                               name: "Lease.pdf"))
        let pages = try await fixture.store.pages(of: item.id)
        let plain = try await fixture.exporter.export(itemName: "Lease", pages: pages, options: ExportOptions(format: .pdf))
        defer { plain.removeTemporaryFiles() }
        let problems = PDFArchive.problems(in: try Data(contentsOf: plain.files[0]))
        #expect(problems.contains("no sRGB output intent") && problems.contains("no metadata"), "\(problems)")
        #expect(problems.contains { $0.contains("a font is not embedded") }, "\(problems)")

        let archived = try await archive(fixture, pages)
        defer { archived.removeTemporaryFiles() }
        #expect(PDFArchive.problems(in: try Data(contentsOf: archived.files[0])).isEmpty, "the same pages, archived")
    }

    /// And a damaged archive: anything after the end, metadata that no
    /// longer agrees with the file's information.
    @Test func theCheckCatchesADamagedArchive() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Only page"])
        let output = try await archive(fixture, pages)
        defer { output.removeTemporaryFiles() }
        let good = try Data(contentsOf: output.files[0])
        #expect(PDFArchive.problems(in: good + Data("trailing".utf8)).contains("after end of file"))
        let text = String(decoding: good, as: UTF8.self)
        let renamed = text.replacingOccurrences(of: "<rdf:li xml:lang=\"x-default\">Report</rdf:li>",
                                                with: "<rdf:li xml:lang=\"x-default\">Rapport</rdf:li>")
        #expect(renamed != text)
        #expect(PDFArchive.problems(in: Data(renamed.utf8)).contains("metadata and information differ on Title"),
                "\(PDFArchive.problems(in: Data(renamed.utf8)))")
    }

    @Test func whatAnArchiveCannotKeepIsRefused() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Only page"])
        await #expect(throws: ExportError.archivalNotPossible) { try await archive(fixture, pages, password: "secret") }
        await #expect(throws: ExportError.archivalNotPossible) {
            try await archive(fixture, pages) { $0.readerPermissions = DocumentPermissions(allowsCopying: false, allowsPrinting: true) }
        }
        let limited = try await fixture.importer.importItem(.data(SyntheticDocuments.restrictedPDF(pages: ["Form"]), name: "Form.pdf"))
        let limitedPages = try await fixture.store.pages(of: limited.id)
        await #expect(throws: ExportError.archivalNotPossible) { try await archive(fixture, limitedPages) }
    }

    /// What the sheet can add over the page: placed pictures, a watermark,
    /// the PaperTack mark and page numbers. Still within the rules, the numbers still words.
    @Test func whatIsDrawnOverThePageKeepsToTheRules() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Lease"])
        let picture = try fixture.store.assets.store(SyntheticDocuments.image(width: 40, height: 30, type: .png), kind: .png,
                                                     originalFilename: "logo.png")
        _ = try await fixture.store.placeImage(picture, on: pages[0].id, frame: CGRect(x: 300, y: 500, width: 120, height: 90))
        // And one with see-through parts, as a signature or a stamp has: a soft mask too.
        let signature = try fixture.store.assets.store(
            SyntheticDocuments.image(width: 60, height: 20, type: .png, transparentBackground: true), kind: .png,
            originalFilename: "signature.png")
        _ = try await fixture.store.placeImage(signature, on: pages[0].id, frame: CGRect(x: 80, y: 600, width: 180, height: 60))
        let refreshed = try await fixture.store.pages(of: pages[0].itemID)
        let output = try await archive(fixture, refreshed) {
            $0.watermark = Watermark(preset: .confidential, text: "CONFIDENTIAL")
            // The PaperTack mark with its logo, which is drawn through a
            // clipping mask: Core Graphics flags that for smoothing even at
            // an interpolation quality of `.none`.
            $0.attribution = .attribution(name: "PaperTack", logo: WatermarkLogo(name: "mark", template: Self.logo))
            $0.pageMarks = PageMarks(numbers: .plain)
        }
        defer { output.removeTemporaryFiles() }
        let data = try Data(contentsOf: output.files[0])
        #expect(PDFArchive.problems(in: data).isEmpty, "\(PDFArchive.problems(in: data))")
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("/Interpolate true"), "no picture asks to be smoothed")
        #expect(text.contains("/SMask"), "the see-through picture kept its soft mask")
        #expect(PDFDocument(data: data)?.page(at: 0)?.string?.contains("1") == true, "the page number, as words")
    }

    private static let logo: CGImage = {
        let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 4, y: 4, width: 24, height: 24))
        return ctx.makeImage()!
    }()

    /// The flag turned off in place: only in an object's dictionary, never
    /// in a stream's data, at the same length, so the file still opens and
    /// its offsets hold.
    @Test func theSmoothingFlagIsTurnedOffInPlace() throws {
        let data = "Q /Interpolate true\n/Width 1 q"
        let objects = ["<< /Type /Catalog /Pages 2 0 R >>",
                       "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
                       "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] /Contents 4 0 R /Resources << /XObject << /I 5 0 R >> >> >>",
                       "<< /Length \(data.utf8.count) >>\nstream\n\(data)\nendstream",
                       "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /Interpolate true\n/ColorSpace /DeviceGray /BitsPerComponent 8 /Name (a >> b) /Length 1 >>\nstream\nx\nendstream"]
        var text = "%PDF-1.3\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        text += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        var bytes = Array(text.utf8)
        let before = bytes.count
        try PDFArchive.unflagSmoothing(&bytes)
        let after = String(decoding: bytes, as: UTF8.self)
        #expect(bytes.count == before)
        #expect(after.contains("/Interpolate false/ColorSpace /DeviceGray"), "the image's flag")
        #expect(after.contains("Q /Interpolate true\n/Width 1 q"), "the stream's data left as it was")
        #expect(CGPDFDocument(CGDataProvider(data: Data(bytes) as CFData)!)?.numberOfPages == 1)
    }

    /// A form archived is a picture of the form: the sheet is told its
    /// fields are lost, and the file written has none.
    @Test func anArchivedFormSaysItsFieldsAreLost() async throws {
        let fixture = try ExportFixture()
        let item = try await fixture.importer.importItem(.data(SyntheticDocuments.acroFormPDF(), name: "Agreement"))
        let pages = try await fixture.store.pages(of: item.id)
        #expect(try await fixture.exporter.formFieldFate(of: pages, options: ExportOptions(format: .pdf), password: nil) == .kept)
        var options = ExportOptions(format: .pdf)
        options.archival = true
        #expect(try await fixture.exporter.formFieldFate(of: pages, options: options, password: nil) == .lost)
        let output = try await fixture.exporter.export(itemName: "Agreement", pages: pages, options: options)
        defer { output.removeTemporaryFiles() }
        let data = try Data(contentsOf: output.files[0])
        #expect(PDFArchive.problems(in: data).isEmpty, "\(PDFArchive.problems(in: data))")
        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.page(at: 0)?.annotations.isEmpty == true, "no widgets")
        #expect(!String(decoding: data, as: UTF8.self).contains("/AcroForm"))
        #expect(pdf.page(at: 0)?.string?.contains("Agreement") == true)
    }

    @Test(arguments: [("D:20261126162126Z00'00'", "2026-11-26T16:21:26Z"),
                      ("D:20261126162126+01'00'", "2026-11-26T16:21:26+01:00"),
                      ("D:20261126162126-05'30'", "2026-11-26T16:21:26-05:30"),
                      ("D:20261126162126", "2026-11-26T16:21:26")])
    func pdfDatesAreWrittenAsXMPDates(_ pdf: String, _ xmp: String) {
        #expect(PDFArchive.isoDate(pdf) == xmp)
    }

    @Test func aDateThatIsNotOneIsRefused() {
        #expect(PDFArchive.isoDate("D:2026") == nil && PDFArchive.isoDate("yesterday") == nil)
    }
}
