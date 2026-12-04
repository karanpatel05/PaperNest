import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperTackCore
@testable import PaperTackExport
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
/// And the description set in Properties, which iOS 27's PDFKit dropped from
/// a re-written original until it was saved through `PDFKitSave`
/// (2026-12-04).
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

    private static let description = DocumentInfo(title: "The Book", author: "A. Writer", subject: "Chapters",
                                                  keywords: ["one", "été"])

    /// The description set in Properties, in the file.
    private func expectDescription(_ document: PDFDocument, _ what: Comment) {
        let attributes = document.documentAttributes ?? [:]
        #expect(attributes[PDFDocumentAttribute.titleAttribute] as? String == "The Book", "no title: \(what)")
        #expect(attributes[PDFDocumentAttribute.authorAttribute] as? String == "A. Writer", "no author: \(what)")
        #expect(attributes[PDFDocumentAttribute.subjectAttribute] as? String == "Chapters", "no subject: \(what)")
        let keywords = (attributes[PDFDocumentAttribute.keywordsAttribute] as? [String])?.joined(separator: ", ")
            ?? attributes[PDFDocumentAttribute.keywordsAttribute] as? String
        #expect(keywords?.contains("été") == true, "no keywords: \(what)")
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
        _ = try await library.store.setDocumentInfo(Self.description, of: item.id)
        let output = try await library.exporter.export(itemName: item.name, pages: pages, options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output)
        expectOutlineAndLink(document, "with a description")
        expectDescription(document, "with a description")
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

    // MARK: - The description through every save (iOS 27, 2026-12-04)

    @Test func aDescriptionUnderAPasswordIsKept() async throws {
        let (library, item, pages) = try await book()
        _ = try await library.store.setDocumentInfo(Self.description, of: item.id)
        let output = try await library.exporter.export(itemName: item.name, pages: pages, options: ExportOptions(format: .pdf),
                                                       password: "outline-2")
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output, password: "outline-2")
        #expect(document.isEncrypted)
        expectDescription(document, "under a password")
        expectOutlineAndLink(document, "described, under a password")
    }

    @Test func aDescriptionWithACommentIsKept() async throws {
        let (library, item, pages) = try await book()
        _ = try await library.store.setDocumentInfo(Self.description, of: item.id)
        _ = try await library.store.setPageComment(on: pages[0].id, replacing: nil, text: "Start here")
        let output = try await library.exporter.export(itemName: item.name, pages: try await library.store.pages(of: item.id),
                                                       options: ExportOptions(format: .pdf, includesComments: true))
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output)
        expectDescription(document, "with a comment")
        expectOutlineAndLink(document, "described, with a comment")
    }

    /// One page turned, the others copied as they are: a fresh document is
    /// assembled from both (`replaceWithSourcePages`), which keeps the
    /// description on iOS 27 as it is (measured). Pinned so it stays kept.
    /// Its outline goes, as any rebuild's does; the link on the copied page
    /// stays.
    @Test func aDescriptionWithAnEditedPageIsKept() async throws {
        let (library, item, pages) = try await book()
        _ = try await library.store.setDocumentInfo(Self.description, of: item.id)
        var turned = pages[1].transform
        turned.rotation = turned.rotation.rotatedClockwise()
        _ = try await library.store.updateTransform(pages[1].id, to: turned)
        let output = try await library.exporter.export(itemName: item.name, pages: try await library.store.pages(of: item.id),
                                                       options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        let document = try readBack(output)
        #expect(document.pageCount == 3)
        expectDescription(document, "with an edited page")
        let link = document.page(at: 0)?.annotations.first { $0.type == "Link" }
        #expect(link?.url?.absoluteString == HandWrittenPDF.linkURL, "the link on the copied page is gone")
    }

    /// The save itself, for a document opened from a file (which iOS 27
    /// writes without the description it is given) and for a fresh one
    /// (which keeps it there anyway): the description is in the bytes,
    /// encrypted or not. On the Mac PDFKit already writes it and nothing is
    /// added.
    @Test func aSavedDocumentKeepsTheDescriptionItIsGiven() throws {
        let source = try #require(PDFDocument(data: Self.source))
        let attributes: [PDFDocumentAttribute: Any] = [
            .titleAttribute: "The Book", .authorAttribute: "A. Writer", .subjectAttribute: "Chapters",
            .keywordsAttribute: "one, été", .creatorAttribute: "PaperTack",
            .creationDateAttribute: Date(timeIntervalSince1970: 1_800_000_000)]
        func fresh() throws -> PDFDocument {
            let document = PDFDocument()
            document.insert(try #require(source.page(at: 0)?.copy() as? PDFPage), at: 0)
            return document
        }
        let original = try #require(PDFDocument(data: Self.source))
        let saved = try #require(PDFKitSave.data(of: original, attributes: attributes))
        let opened = try #require(PDFDocument(data: saved))
        expectDescription(opened, "a document opened from a file")
        expectOutlineAndLink(opened, "a document opened from a file, saved with a description")
        let data = try #require(PDFKitSave.data(of: try fresh(), attributes: attributes))
        let plain = try #require(PDFDocument(data: data))
        expectDescription(plain, "a fresh document")
        // The creator too. Not the dates: the Mac's PDFKit writes its own.
        #expect(plain.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String == "PaperTack")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackInfo-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let wrote = PDFKitAnnotationLock.run {
            PDFKitSave.write(PDFDocument(data: Self.source)!, attributes: attributes, to: url,
                             options: [.userPasswordOption: "info-1", .ownerPasswordOption: "info-1"])
        }
        #expect(wrote)
        let locked = try #require(PDFDocument(url: url))
        #expect(locked.isEncrypted && locked.unlock(withPassword: "info-1"))
        expectDescription(locked, "a document opened from a file, under a password")
        expectOutlineAndLink(locked, "a document opened from a file, under a password")
    }

    /// The update is added only where it is safe: never to an encrypted
    /// file, and never to bytes that do not end in a classic trailer.
    @Test func theInfoUpdateLeavesWhatItCannotUpdateAlone() throws {
        #expect(PDFInfoUpdate.appending([("Title", "(X)")], to: Data("not a pdf".utf8)) == nil)
        let source = try #require(PDFDocument(data: Self.source))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackInfo-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(source.write(to: url, withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "x"]))
        #expect(PDFInfoUpdate.appending([("Title", "(X)")], to: try Data(contentsOf: url)) == nil, "updated an encrypted file")
        let updated = try #require(PDFInfoUpdate.appending([("Title", "<FEFF0058>")], to: Self.source))
        #expect(PDFDocument(data: updated)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "X")
        expectOutlineAndLink(try #require(PDFDocument(data: updated)), "after an update")
    }
}
