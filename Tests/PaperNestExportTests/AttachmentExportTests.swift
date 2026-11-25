import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// What becomes of the files a PDF carries when it is exported. An untouched
/// PDF handed back as it came keeps them. Any export that PDFKit writes or
/// writes again drops them: PDFKit keeps neither a PDF's embedded files nor
/// the files behind its paperclips (measured on the Mac, 2026-11-24). This
/// pins what each path does today, so a change to it is seen.
@Suite struct AttachmentExportTests {
    private let report = SyntheticDocuments.attachmentsPDF(pages: ["Quarterly report", "Appendix"], attachments: [
        SyntheticAttachment(Data("name,total\nA,12\n".utf8), name: "totals.csv", compressed: true),
        SyntheticAttachment(Data("Bring the receipts.".utf8), name: "notes.txt", page: 1),
    ])

    /// The PDF's embedded files, and the paperclips that still hold a file.
    private func carried(_ document: CGPDFDocument) -> Carried {
        var embedded = 0
        var names: CGPDFDictionaryRef?, tree: CGPDFDictionaryRef?, pairs: CGPDFArrayRef?
        if let catalog = document.catalog, CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
           CGPDFDictionaryGetDictionary(names, "EmbeddedFiles", &tree), let tree,
           CGPDFDictionaryGetArray(tree, "Names", &pairs), let pairs {
            embedded = CGPDFArrayGetCount(pairs) / 2
        }
        var onPages = 0
        for number in 1...max(1, document.numberOfPages) {
            var list: CGPDFArrayRef?
            guard let page = document.page(at: number)?.dictionary, CGPDFDictionaryGetArray(page, "Annots", &list),
                  let list else { continue }
            for index in 0..<CGPDFArrayGetCount(list) {
                var annotation: CGPDFDictionaryRef?, spec: CGPDFDictionaryRef?, files: CGPDFDictionaryRef?
                var stream: CGPDFStreamRef?
                if CGPDFArrayGetDictionary(list, index, &annotation), let annotation,
                   CGPDFDictionaryGetDictionary(annotation, "FS", &spec), let spec,
                   CGPDFDictionaryGetDictionary(spec, "EF", &files), let files,
                   CGPDFDictionaryGetStream(files, "F", &stream) { onPages += 1 }
            }
        }
        return Carried(embedded: embedded, onPages: onPages)
    }

    private struct Carried: Equatable {
        var embedded: Int
        var onPages: Int
        static let both = Carried(embedded: 1, onPages: 1)
        static let none = Carried(embedded: 0, onPages: 0)
    }

    private func export(_ fixture: ExportFixture, _ pages: [Page], password: String? = nil,
                        _ change: (inout ExportOptions) -> Void = { _ in }) async throws -> Carried {
        var options = ExportOptions(format: .pdf)
        change(&options)
        let output = try await fixture.exporter.export(itemName: "Report", pages: pages, options: options, password: password)
        defer { output.removeTemporaryFiles() }
        let document = try #require(CGPDFDocument(output.files[0] as CFURL))
        // Read as the person given the password would.
        if let password { #expect(document.unlockWithPassword(password)) }
        return carried(document)
    }

    @Test func onlyAnUntouchedPDFKeepsItsFiles() async throws {
        let fixture = try ExportFixture()
        let item = try await fixture.importer.importItem(.data(report, name: "Report.pdf"))
        let pages = try await fixture.store.pages(of: item.id)
        guard case .pdfPage(let asset, _) = pages[0].content else { Issue.record("not a PDF page"); return }
        let original = try #require(CGPDFDocument(try await fixture.store.originalURL(for: asset) as CFURL))
        #expect(carried(original) == .both, "the fixture carries one of each")

        #expect(try await export(fixture, pages) == .both, "handed back as it came: both kept")
        #expect(try await export(fixture, pages) { $0.pageMarks = PageMarks(numbers: .plain) } == .none,
                "drawn again with page numbers: both dropped")
        #expect(try await export(fixture, pages, password: "secret") == .none, "written with a password: both dropped")
        _ = try await fixture.store.setPageComment(on: pages[0].id, replacing: nil, text: "Check the total")
        #expect(try await export(fixture, pages) { $0.includesComments = true } == .none,
                "written again by PDFKit to add the comments: both dropped")
        #expect(try await export(fixture, pages) == .both, "a comment not asked for leaves the PDF untouched")
        let ink = InkStroke(tool: .pen, color: .black, width: 2, points: [InkPoint(x: 10, y: 10), InkPoint(x: 50, y: 50)])
        try await fixture.store.saveObject(PageObject(pageID: pages[1].id, zKey: "z", payload: .ink(ink), modifiedAt: Date()))
        #expect(try await export(fixture, pages) == .none, "a page with ink is drawn again: both dropped")
    }
}
