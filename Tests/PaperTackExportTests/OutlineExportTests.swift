import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperTackCore
import PaperTackExport
import PaperTackImport
import PaperTackRender
import PaperTackStore
// In the package the PDF comes from the test-support module; in the iOS
// app's canvas test target the file is compiled in alongside this one.
#if canImport(PaperTackTestSupport)
import PaperTackTestSupport
#endif

/// A PDF's table of contents, and a link on its page, through each export
/// that hands its file back: as it came, and written again by PDFKit with a
/// description, under a password, with reader limits, or with a comment.
///
/// Run on the Mac (`swift test`) **and on iOS** (the `PaperTack-Canvas`
/// scheme): iOS 27.0's PDFKit drops an outline it writes (QA, 2026-12-03)
/// where the Mac's keeps it, so a Mac run alone proves nothing for iOS. The
/// source is written by hand (`HandWrittenPDF`), never by PDFKit, so it
/// carries its outline on both.
@Suite struct OutlineExportTests {
    private final class Library: @unchecked Sendable {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackOutline-\(UUID().uuidString)")
        let store: LibraryStore
        let importer: DocumentImporter
        let exporter: Exporter
        init() throws {
            store = try LibraryStore(directory: url)
            importer = DocumentImporter(store: store)
            exporter = Exporter(renderer: PageRenderer(store: store))
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private static let source = HandWrittenPDF.outlined(
        pages: ["Chapter one text", "Chapter two text", "Chapter three text"],
        entries: [("One", 0, [("One A", 0)]), ("Two", 1, []), ("Three", 2, [])])

    private func book() async throws -> (Library, PaperTackCore.LibraryItem, [Page]) {
        let library = try Library()
        let item = try await library.importer.importItem(.data(Self.source, name: "Book"))
        return (library, item, try await library.store.pages(of: item.id))
    }

    private func readBack(_ output: ExportOutput, password: String? = nil) throws -> PDFDocument {
        let document = try #require(PDFDocument(url: output.files[0]), "the export does not open")
        if let password { #expect(document.unlock(withPassword: password), "the password does not open it") }
        return document
    }

    /// The table of contents, nested as written, and the link on page 1.
    private func expectOutlineAndLink(_ document: PDFDocument, _ what: Comment) {
        let root = document.outlineRoot
        #expect(root?.numberOfChildren == 3, "the table of contents is gone: \(what)")
        #expect(root?.child(at: 0)?.label == "One", "\(what)")
        #expect(root?.child(at: 0)?.numberOfChildren == 1, "the nesting was flattened: \(what)")
        #expect(root?.child(at: 2)?.label == "Three", "\(what)")
        #expect(root?.child(at: 1)?.destination?.page.map { document.index(for: $0) } == 1,
                "an entry no longer leads to its page: \(what)")
        let link = document.page(at: 0)?.annotations.first { $0.type == "Link" }
        #expect(link?.url?.absoluteString == HandWrittenPDF.linkURL, "the link on the page is gone: \(what)")
    }

    /// The fixture itself, read on this OS: a test of export is worth
    /// nothing if the source has no outline to lose.
    @Test func theSourceCarriesItsOutlineAndLink() throws {
        let document = try #require(PDFDocument(data: Self.source))
        #expect(document.pageCount == 3)
        expectOutlineAndLink(document, "the source")
    }

    @Test func anUneditedExportKeepsThem() async throws {
        let (library, item, pages) = try await book()
        let output = try await library.exporter.export(itemName: item.name, pages: pages, options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        expectOutlineAndLink(try readBack(output), "unedited")
    }

    @Test func anExportWithADescriptionKeepsThem() async throws {
        let (library, item, pages) = try await book()
        _ = try await library.store.setDocumentInfo(DocumentInfo(title: "The Book", author: "A. Writer"), of: item.id)
        let output = try await library.exporter.export(itemName: item.name, pages: pages, options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output)
        expectOutlineAndLink(document, "with a description")
        // iOS 27.0's PDFKit writes no description it is given: the file's
        // Info holds only its Producer (TEST_MATRIX, 2026-12-04). Known there
        // until the export writes the description another way; kept on the
        // Mac and in a rebuilt export.
        withKnownIssue("iOS 27's PDFKit drops a description it is given", isIntermittent: true) {
            #expect(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "The Book")
        } when: {
            #if os(iOS)
            true
            #else
            false
            #endif
        }
    }

    @Test func anExportUnderAPasswordKeepsThem() async throws {
        let (library, item, pages) = try await book()
        let output = try await library.exporter.export(itemName: item.name, pages: pages, options: ExportOptions(format: .pdf),
                                                       password: "outline-1")
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output, password: "outline-1")
        #expect(document.isEncrypted)
        expectOutlineAndLink(document, "under a password")
    }

    @Test func anExportWithReaderLimitsKeepsThem() async throws {
        let (library, item, pages) = try await book()
        var options = ExportOptions(format: .pdf)
        options.readerPermissions = DocumentPermissions(allowsCopying: false, allowsPrinting: true)
        let output = try await library.exporter.export(itemName: item.name, pages: pages, options: options)
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output)
        #expect(!document.allowsCopying)
        expectOutlineAndLink(document, "with reader limits")
    }

    @Test func anExportWithACommentKeepsThem() async throws {
        let (library, item, pages) = try await book()
        _ = try await library.store.setPageComment(on: pages[1].id, replacing: nil, text: "Check this chapter")
        let commented = try await library.store.pages(of: item.id)
        let output = try await library.exporter.export(itemName: item.name, pages: commented,
                                                       options: ExportOptions(format: .pdf, includesComments: true))
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output)
        #expect(document.page(at: 1)?.annotations.contains { $0.type == "Text" && $0.contents == "Check this chapter" } == true,
                "the comment did not go with it")
        expectOutlineAndLink(document, "with a comment")
    }
}
