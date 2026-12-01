import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestRender
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// A document's description (`DocumentInfo`) in the PDFs exported from it,
/// read back from the written file on every path the writer can take: drawn,
/// some pages put back from their source, the source handed back whole
/// (written again through PDFKit, so its form keeps its fields), under a
/// password, with comments attached, and archival (the XMP saying the same).
/// With nothing set an export is exactly what it was.
@Suite struct DocumentInfoExportTests {
    /// Accents, an ampersand, angle brackets and quotes: what has to survive
    /// a PDF string and XMP alike.
    private let described = DocumentInfo(title: "Bail 2026 — été & <annexe>", author: "Ana \"Ñandú\" Ruiz",
                                         subject: "Lease & its annex", keywords: ["lease", "été", "2026"])

    private func export(_ fixture: ExportFixture, _ pages: [Page], password: String? = nil,
                        _ change: (inout ExportOptions) -> Void = { _ in }) async throws -> Data {
        var options = ExportOptions(format: .pdf, paperSize: .original)
        change(&options)
        let output = try await fixture.exporter.export(itemName: "Lease", pages: pages, options: options, password: password)
        defer { output.removeTemporaryFiles() }
        return try Data(contentsOf: output.files[0])
    }

    /// What the file says about itself, unlocked with `password` if it needs one.
    private func properties(_ data: Data, password: String? = nil) throws -> PDFProperties {
        guard let password else { return try #require(PDFProperties.read(data)) }
        let document = try #require(PDFDocument(data: data))
        #expect(document.unlock(withPassword: password))
        let attributes = document.documentAttributes ?? [:]
        let keywords: [String] = switch attributes[PDFDocumentAttribute.keywordsAttribute] {
        case let list as [String]: list
        case let line as String: DocumentInfo.keywords(from: line)
        default: []
        }
        return PDFProperties(title: attributes[PDFDocumentAttribute.titleAttribute] as? String,
                             author: attributes[PDFDocumentAttribute.authorAttribute] as? String,
                             subject: attributes[PDFDocumentAttribute.subjectAttribute] as? String,
                             keywords: keywords.map { $0.trimmingCharacters(in: .whitespaces) },
                             version: "", pageCount: document.pageCount)
    }

    private func expectDescribed(_ found: PDFProperties, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(found.title == described.title, "\(label): title \(String(describing: found.title))", sourceLocation: sourceLocation)
        #expect(found.author == described.author, "\(label): author \(String(describing: found.author))", sourceLocation: sourceLocation)
        #expect(found.subject == described.subject, "\(label): subject \(String(describing: found.subject))", sourceLocation: sourceLocation)
        #expect(found.keywords == described.keywords, "\(label): keywords \(found.keywords)", sourceLocation: sourceLocation)
    }

    private func notebook(_ fixture: ExportFixture) async throws -> [Page] {
        let item = try await fixture.store.createItem(kind: .notebook, name: "Notes", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .template(.blank)),
        ], assets: [])
        return try await fixture.store.pages(of: item.id)
    }

    private func form(_ fixture: ExportFixture) async throws -> (Data, [Page]) {
        let source = SyntheticDocuments.acroFormPDF(fields: [.init(name: "customer"), .init(name: "city")])
        let item = try await fixture.importer.importItem(.data(source, name: "Agreement"))
        return (source, try await fixture.store.pages(of: item.id))
    }

    /// The names of the form's fields, as another reader finds them.
    private func fieldNames(_ data: Data, password: String? = nil) -> [String] {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return [] }
        if let password, !document.isUnlocked { _ = document.unlockWithPassword(password) }
        var form: CGPDFDictionaryRef?
        var fields: CGPDFArrayRef?
        guard let catalog = document.catalog, CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
              CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return [] }
        return (0..<CGPDFArrayGetCount(fields)).compactMap { index -> String? in
            var field: CGPDFDictionaryRef?
            var title: CGPDFStringRef?
            guard CGPDFArrayGetDictionary(fields, index, &field), let field,
                  CGPDFDictionaryGetString(field, "T", &title), let title else { return nil }
            return CGPDFStringCopyTextString(title) as String?
        }
    }

    // MARK: - Nothing set

    @Test func withNothingSetAnExportIsWhatItWas() async throws {
        let fixture = try ExportFixture()
        let pages = try await notebook(fixture)
        let drawn = try properties(try await export(fixture, pages))
        #expect(drawn.title == "Lease" && drawn.author == nil && drawn.subject == nil && drawn.keywords.isEmpty)

        let (source, formPages) = try await form(fixture)
        #expect(try await export(fixture, formPages) == source, "the unchanged original is no longer handed back byte for byte")
    }

    // MARK: - Each path

    @Test func aDrawnExportCarriesTheDescription() async throws {
        let fixture = try ExportFixture()
        let pages = try await notebook(fixture)
        try await fixture.store.setDocumentInfo(described, of: pages[0].itemID)
        expectDescribed(try properties(try await export(fixture, pages)), "drawn")
    }

    /// Only the author set: the title stays the document's name.
    @Test func whatIsNotSetIsLeftAsItWas() async throws {
        let fixture = try ExportFixture()
        let pages = try await notebook(fixture)
        try await fixture.store.setDocumentInfo(DocumentInfo(author: "Ana"), of: pages[0].itemID)
        let found = try properties(try await export(fixture, pages))
        #expect(found.title == "Lease" && found.author == "Ana" && found.subject == nil && found.keywords.isEmpty)
    }

    @Test func theWholeFileHandedBackCarriesItAndKeepsItsForm() async throws {
        let fixture = try ExportFixture()
        let (source, pages) = try await form(fixture)
        try await fixture.store.setDocumentInfo(described, of: pages[0].itemID)
        let data = try await export(fixture, pages)
        #expect(data != source)
        expectDescribed(try properties(data), "handed back")
        #expect(fieldNames(data) == ["customer", "city"], "the form's fields were lost")
    }

    @Test func underAPasswordToo() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await form(fixture)
        try await fixture.store.setDocumentInfo(described, of: pages[0].itemID)
        let data = try await export(fixture, pages, password: "correct-horse")
        expectDescribed(try properties(data, password: "correct-horse"), "password")
        #expect(fieldNames(data, password: "correct-horse") == ["customer", "city"])
    }

    /// One page drawn on, one put back from its source.
    @Test func aDocumentWithSomePagesPutBackCarriesIt() async throws {
        let fixture = try ExportFixture()
        let (item, pages) = try await fixture.importPDF(["First", "Second"])
        let ink = InkStroke(tool: .pen, color: RGBAColor(red: 0, green: 0, blue: 0), width: 2,
                            points: [InkPoint(x: 80, y: 400), InkPoint(x: 200, y: 450)])
        try await fixture.store.saveObject(PageObject(pageID: pages[0].id, zKey: "a", payload: .ink(ink), modifiedAt: Date()))
        try await fixture.store.setDocumentInfo(described, of: item.id)
        expectDescribed(try properties(try await export(fixture, try await fixture.store.pages(of: item.id))), "put back")
    }

    @Test func withCommentsAttached() async throws {
        let fixture = try ExportFixture()
        let (item, pages) = try await fixture.importPDF(["Page"])
        _ = try await fixture.store.setPageComment(on: pages[0].id, replacing: nil, text: "Check the date")
        try await fixture.store.setDocumentInfo(described, of: item.id)
        let data = try await export(fixture, pages) { $0.includesComments = true }
        expectDescribed(try properties(data), "comments")
        #expect((PDFDocument(data: data)?.page(at: 0)?.annotations ?? []).contains { $0.type == "Text" })
    }

    /// PDF/A wants every entry of the information in the XMP too, the same:
    /// the app's own check finds none missing or different.
    @Test func anArchivalCopySaysTheSameInItsMetadata() async throws {
        let fixture = try ExportFixture()
        let pages = try await notebook(fixture)
        try await fixture.store.setDocumentInfo(described, of: pages[0].itemID)
        let data = try await export(fixture, pages) { $0.archival = true }
        expectDescribed(try properties(data), "archival")
        #expect(PDFArchive.problems(in: data).isEmpty, "\(PDFArchive.problems(in: data))")
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("<dc:creator><rdf:Seq><rdf:li>Ana &quot;Ñandú&quot; Ruiz</rdf:li></rdf:Seq></dc:creator>"))
        #expect(text.contains("<pdf:Keywords>lease, été, 2026</pdf:Keywords>"))
    }

    /// The archive check catches an XMP that leaves the author out.
    @Test func theArchiveCheckFindsAnAuthorMissingFromTheMetadata() async throws {
        let fixture = try ExportFixture()
        let pages = try await notebook(fixture)
        try await fixture.store.setDocumentInfo(described, of: pages[0].itemID)
        var bytes = [UInt8](try await export(fixture, pages) { $0.archival = true })
        // The same length, so nothing else in the file moves.
        let range = try #require(bytes.firstRange(of: Array("Ruiz</rdf:li></rdf:Seq>".utf8)))
        bytes.replaceSubrange(range, with: Array("Rulz</rdf:li></rdf:Seq>".utf8))
        #expect(PDFArchive.problems(in: Data(bytes)).contains("metadata and information differ on Author"))
    }
}
