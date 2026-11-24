import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// Limits the person exporting chooses — no printing, no copying — read back
/// from the written PDF as any reader gets them, on every way a PDF is
/// written: rebuilt, with a password, the untouched original written again
/// (a form keeping its fields), pages put back untouched, with comments, and
/// together with an author's own limits. A format that cannot carry them is
/// refused rather than written without them.
@Suite struct ReaderLimitsExportTests {
    private let password = "correct-horse"
    private let noCopying = DocumentPermissions(allowsCopying: false, allowsPrinting: true)
    private let noPrinting = DocumentPermissions(allowsCopying: true, allowsPrinting: false)

    private func options(_ limits: DocumentPermissions, format: ExportFormat = .pdf) -> ExportOptions {
        var options = ExportOptions(format: format, paperSize: .original)
        options.readerPermissions = limits
        return options
    }

    /// What anyone opening the file gets, with nothing or with the reader's
    /// password: never as its owner.
    private func limits(of data: Data, userPassword: String? = nil) throws
        -> (encrypted: Bool, opensFreely: Bool, copying: Bool, printing: Bool, pages: Int) {
        let document = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init))
        let opensFreely = document.isUnlocked
        if !opensFreely, let userPassword { _ = document.unlockWithPassword(userPassword) }
        return (document.isEncrypted, opensFreely, document.allowsCopying, document.allowsPrinting, document.numberOfPages)
    }

    /// The form's field names, read from the catalog (after the reader's
    /// password when there is one).
    private func fieldNames(in data: Data, password: String? = nil) -> [String] {
        guard let document = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init) else { return [] }
        if let password, !document.isUnlocked { _ = document.unlockWithPassword(password) }
        return withExtendedLifetime(document) {
            var form: CGPDFDictionaryRef?, fields: CGPDFArrayRef?
            guard let catalog = document.catalog, CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
                  CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return [] }
            return (0..<CGPDFArrayGetCount(fields)).compactMap { index -> String? in
                var field: CGPDFDictionaryRef?, title: CGPDFStringRef?
                guard CGPDFArrayGetDictionary(fields, index, &field), let field,
                      CGPDFDictionaryGetString(field, "T", &title), let title else { return nil }
                return CGPDFStringCopyTextString(title) as String?
            }
        }
    }

    private func drawOn(_ page: Page, _ fixture: ExportFixture) async throws {
        try await fixture.store.saveObject(PageObject(
            pageID: page.id, zKey: "m",
            payload: .ink(InkStroke(tool: .pen, color: .black, width: 20,
                                    points: [InkPoint(x: 300, y: 600), InkPoint(x: 500, y: 600)])),
            modifiedAt: Date()))
    }

    private func export(_ fixture: ExportFixture, _ pages: [Page], _ options: ExportOptions,
                        password: String? = nil) async throws -> Data {
        let output = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: options, password: password)
        defer { output.removeTemporaryFiles() }
        return try Data(contentsOf: output.files[0])
    }

    // MARK: - Every way a PDF is written

    /// Drawn on, so rebuilt: no password, the limits chosen, and it opens for
    /// anyone with exactly those switched off.
    @Test(arguments: [(false, true), (true, false), (false, false)])
    func aRebuiltPDFKeepsTheChosenLimits(copying: Bool, printing: Bool) async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Report"])
        try await drawOn(pages[0], fixture)
        let data = try await export(fixture, pages, options(DocumentPermissions(allowsCopying: copying, allowsPrinting: printing)))
        let read = try limits(of: data)
        #expect(read.encrypted && read.opensFreely && read.pages == 1)
        #expect(read.copying == copying && read.printing == printing)
        let document = try #require(PDFDocument(data: data))
        #expect(document.allowsCopying == copying && document.allowsPrinting == printing, "PDFKit reads them the same")
        #expect(!(document.string ?? "").isEmpty, "a limit on copying does not stop reading")
    }

    /// The password opens it as a reader, never as its owner: the limits
    /// still hold once it is open.
    @Test func withAPasswordTheLimitsHoldOnceOpened() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Report"])
        try await drawOn(pages[0], fixture)
        let data = try await export(fixture, pages, options(noPrinting), password: password)
        let read = try limits(of: data, userPassword: password)
        #expect(read.encrypted && !read.opensFreely)
        #expect(read.copying && !read.printing, "opened with the password, printing is still off")
        let document = try #require(PDFDocument(data: data))
        #expect(document.isLocked && !document.unlock(withPassword: "wrong") && document.unlock(withPassword: password))
        #expect(!document.allowsPrinting)
    }

    /// Nothing done to it: the original is written again with the limits,
    /// not handed back as it came in.
    @Test func anUntouchedOriginalIsWrittenAgainWithTheLimits() async throws {
        let fixture = try ExportFixture()
        let (item, pages) = try await fixture.importPDF(["One", "Two"])
        let page = try #require(pages.first)
        let original = try await fixture.store.assetData(try #require(page.content.assetID)).0
        let data = try await export(fixture, pages, options(noCopying))
        #expect(data != original)
        let read = try limits(of: data)
        #expect(read.encrypted && read.opensFreely && !read.copying && read.printing && read.pages == 2)
        // Nothing chosen: still the original, byte for byte.
        let plain = try await export(fixture, try await fixture.store.pages(of: item.id), ExportOptions(format: .pdf))
        #expect(plain == original)
    }

    /// An untouched form, limited, with and without a password: still a form,
    /// as the export sheet's note says.
    @Test func anUntouchedFormKeepsItsFieldsUnderTheLimits() async throws {
        let fixture = try ExportFixture()
        let source = SyntheticDocuments.acroFormPDF(fields: [.init(name: "customer"), .init(name: "city")])
        let item = try await fixture.importer.importItem(.data(source, name: "Agreement"))
        let pages = try await fixture.store.pages(of: item.id)
        #expect(try await fixture.exporter.formFieldFate(of: pages, options: options(noPrinting), password: nil) == .kept)
        #expect(try await fixture.exporter.formFieldFate(of: pages, options: options(noPrinting), password: password) == .kept)

        let open = try await export(fixture, pages, options(noPrinting))
        #expect(fieldNames(in: open) == ["customer", "city"])
        #expect(try limits(of: open).printing == false && limits(of: open).opensFreely)

        let locked = try await export(fixture, pages, options(noPrinting), password: password)
        let read = try limits(of: locked, userPassword: password)
        #expect(!read.opensFreely && !read.printing && read.copying)
        #expect(fieldNames(in: locked, password: password) == ["customer", "city"])
        let text = String(decoding: locked, as: UTF8.self)
        #expect(text.contains("/AESV2") || text.contains("/AESV3"), "not AES")
    }

    /// Some pages put back untouched beside a drawn one: limited all the same.
    @Test func pagesPutBackUntouchedAreLimitedToo() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Untouched", "Drawn on"])
        try await drawOn(pages[1], fixture)
        let read = try limits(of: try await export(fixture, pages, options(noCopying)))
        #expect(read.encrypted && !read.copying && read.printing && read.pages == 2)
    }

    @Test func commentsWrittenInDoNotLiftTheLimits() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Report"])
        _ = try await fixture.store.setPageComment(on: pages[0].id, replacing: nil, text: "Check this")
        var withComments = options(noCopying)
        withComments.includesComments = true
        let data = try await export(fixture, pages, withComments)
        let read = try limits(of: data)
        #expect(read.encrypted && !read.copying && read.printing)
        #expect(try #require(PDFDocument(data: data)?.page(at: 0)).annotations.contains { $0.type == "Text" })
    }

    /// An author's limits and the chosen ones together: each kept.
    @Test func theAuthorsLimitsAndTheChosenOnesCombine() async throws {
        let fixture = try ExportFixture()
        let source = SyntheticDocuments.restrictedPDF(pages: ["Application"], allowsCopying: false, allowsPrinting: true)
        let item = try await fixture.importer.importItem(.data(source, name: "Form.pdf"))
        let pages = try await fixture.store.pages(of: item.id)
        let read = try limits(of: try await export(fixture, pages, options(noPrinting)))
        #expect(read.encrypted && !read.copying && !read.printing, "the author's no-copying and the chosen no-printing")
        let unlocked = try limits(of: try await export(fixture, pages, options(noPrinting), password: password), userPassword: password)
        #expect(!unlocked.copying && !unlocked.printing)
    }

    // MARK: - Refused

    @Test(arguments: [ExportFormat.jpeg, .png, .txt, .docx])
    func aFormatThatCannotCarryLimitsIsRefused(_ format: ExportFormat) async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Report"])
        await #expect(throws: ExportError.limitsNotSupported) {
            _ = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: options(noCopying, format: format))
        }
    }
}
