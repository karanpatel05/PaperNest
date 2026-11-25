import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestImport

/// Files carried inside a document's original PDFs: listed for the pages the
/// document has now, each written out byte for byte under a safe name, an
/// original missing from the device counted rather than hidden, and the
/// file's untrusted numbers kept to.
@Suite struct PDFAttachmentsTests {
    private func library() throws -> (URL, LibraryStore) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDFAttachments-\(UUID().uuidString)")
        return (url, try LibraryStore(directory: url))
    }

    private let csv = Data("name,total\nA,12\nB,30\n".utf8)
    private let notes = Data("Bring the receipts.".utf8)

    private var report: Data {
        SyntheticDocuments.attachmentsPDF(pages: ["Quarterly report", "Appendix"], attachments: [
            SyntheticAttachment(csv, name: "totals.csv", unicodeName: "totals.csv", description: "Quarter totals",
                                mimeType: "text/csv", modified: "D:20261120093000Z", compressed: true),
            SyntheticAttachment(Data(), name: "elsewhere.pdf", external: true),
            SyntheticAttachment(notes, name: "../../etc/notes.txt", description: "See the notes", page: 1),
        ])
    }

    /// One PDF as a document, its pages in the given order of the file's.
    private func document(_ store: LibraryStore, _ data: Data, name: String = "Report.pdf",
                          pages order: [Int]) async throws -> [Page] {
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: name)
        let item = try await store.createItem(kind: .document, name: "Report", pages: order.map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        return try await store.pages(of: item.id)
    }

    @Test func theFilesOwnAndAPagesAttachmentsAreListed() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await DocumentImporter(store: store).importItem(.data(report, name: "Report.pdf"))
        let pages = try await store.pages(of: item.id)
        let listing = await PDFAttachmentsInLibrary.list(in: pages, store: store)
        #expect(listing.unreadableSources == 0)
        #expect(listing.attachments.map(\.name) == ["totals.csv", "notes.txt"], "the external one has nothing to open")

        let totals = listing.attachments[0]
        #expect(totals.place == .file)
        #expect(totals.description == "Quarter totals" && totals.mimeType == "text/csv")
        #expect(totals.size == csv.count)
        var parts = DateComponents(year: 2026, month: 11, day: 20, hour: 9, minute: 30)
        parts.timeZone = TimeZone(identifier: "UTC")
        #expect(totals.modified == Calendar(identifier: .gregorian).date(from: parts))
        #expect(totals.source == nil, "one file: no need to say which")
        #expect(totals.mayCopy)

        let pinned = listing.attachments[1]
        #expect(pinned.place == .page(pages[1].id, number: 2))
        #expect(pinned.description == "See the notes")
        #expect(pinned.id.hasSuffix("/page/\(pages[1].id.rawValue)/0"))
    }

    @Test func eachIsWrittenOutWholeInAFolderOfItsOwn() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await document(store, report, pages: [0, 1])
        let listing = await PDFAttachmentsInLibrary.list(in: pages, store: store)
        let out = url.appendingPathComponent("out")
        let totals = try await PDFAttachmentsInLibrary.extract(listing.attachments[0], store: store, into: out)
        #expect(try Data(contentsOf: totals) == csv, "decompressed byte for byte")
        #expect(totals.lastPathComponent == "totals.csv")
        let pinned = try await PDFAttachmentsInLibrary.extract(listing.attachments[1], store: store, into: out)
        #expect(try Data(contentsOf: pinned) == notes)
        #expect(pinned.lastPathComponent == "notes.txt", "a name with ../ loses the path")
        #expect(pinned.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path
                == out.standardizedFileURL.path, "and stays where it was put")
        let again = try await PDFAttachmentsInLibrary.extract(listing.attachments[0], store: store, into: out)
        #expect(again != totals && FileManager.default.fileExists(atPath: totals.path), "two copies never share a folder")
    }

    @Test func aNameTreeSplitAcrossKidsIsReadInOrder() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = SyntheticDocuments.attachmentsPDF(pages: ["Only page"], attachments: [
            SyntheticAttachment(Data("1".utf8), name: "one.txt"),
            SyntheticAttachment(Data("2".utf8), name: "two.txt", compressed: true),
            SyntheticAttachment(Data("3".utf8), name: "three.txt"),
        ], splitIntoKids: true)
        let pages = try await document(store, data, pages: [0])
        let listing = await PDFAttachmentsInLibrary.list(in: pages, store: store)
        #expect(listing.attachments.map(\.name) == ["one.txt", "two.txt", "three.txt"])
        let out = url.appendingPathComponent("out")
        let three = try await PDFAttachmentsInLibrary.extract(listing.attachments[2], store: store, into: out)
        #expect(try Data(contentsOf: three) == Data("3".utf8))
    }

    /// Pages from two files, moved, repeated and left out: each file's own
    /// attachments once, a page's under each of its numbers here, and the
    /// files named.
    @Test func aDocumentOfSeveralFilesListsWhatItsPagesShowNow() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let first = try store.assets.store(report, kind: .pdf, originalFilename: "Report.pdf")
        let second = try store.assets.store(SyntheticDocuments.attachmentsPDF(pages: ["Cover", "Contract"], attachments: [
            SyntheticAttachment(Data("signed".utf8), name: "signature.txt", page: 0),
            SyntheticAttachment(Data("terms".utf8), name: "terms.txt"),
        ]), kind: .pdf, originalFilename: "Contract.pdf")
        func page(_ asset: AssetFileStore.StagedAsset, _ index: Int) -> LibraryStore.NewPage {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: index))
        }
        // Contract's cover, the report's appendix, the cover again; the
        // report's first page and the contract's second are not here.
        let item = try await store.createItem(kind: .document, name: "Merged",
                                              pages: [page(second, 0), page(first, 1), page(second, 0)],
                                              assets: [first, second])
        let pages = try await store.pages(of: item.id)
        let listing = await PDFAttachmentsInLibrary.list(in: pages, store: store)
        #expect(listing.attachments.map(\.name) == ["terms.txt", "totals.csv", "signature.txt", "notes.txt", "signature.txt"])
        #expect(listing.attachments.map(\.source) == ["Contract.pdf", "Report.pdf", "Contract.pdf", "Report.pdf", "Contract.pdf"])
        #expect(listing.attachments.suffix(3).map(\.place) == [.page(pages[0].id, number: 1), .page(pages[1].id, number: 2),
                                                              .page(pages[2].id, number: 3)])
        #expect(Set(listing.attachments.map(\.id)).count == 5, "a repeated page's attachment has an id of its own")
    }

    @Test func anOriginalNotOnThisDeviceIsCountedNotHidden() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await document(store, report, pages: [0, 1])
        let listed = await PDFAttachmentsInLibrary.list(in: pages, store: store)
        guard case .pdfPage(let asset, _) = pages[0].content else { Issue.record("not a PDF page"); return }
        try FileManager.default.removeItem(at: try await store.originalURL(for: asset))
        let listing = await PDFAttachmentsInLibrary.list(in: pages, store: store)
        #expect(listing.attachments.isEmpty && listing.unreadableSources == 1)
        await #expect(throws: PDFAttachmentsInLibrary.Failure.notOnDevice) {
            try await PDFAttachmentsInLibrary.extract(listed.attachments[0], store: store, into: url.appendingPathComponent("out"))
        }
    }

    @Test func pagesThatAreNotPDFsHaveNone() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let book = try await store.createItem(kind: .notebook, name: "Notes", pages: [], assets: [])
        _ = try await store.addNotebookPage(.lined, to: book.id, after: nil)
        let listing = await PDFAttachmentsInLibrary.list(in: try await store.pages(of: book.id), store: store)
        #expect(listing == PDFAttachmentsInLibrary.Listing())
    }

    /// The size the file declares is checked before anything is inflated.
    @Test func aFileClaimingToBeHugeIsNotOpened() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = SyntheticDocuments.attachmentsPDF(pages: ["Only page"], attachments: [
            SyntheticAttachment(Data("small".utf8), name: "bomb.bin", declaredSize: PDFAttachmentReader.maximumBytes + 1,
                                compressed: true),
        ])
        let pages = try await document(store, data, pages: [0])
        let listing = await PDFAttachmentsInLibrary.list(in: pages, store: store)
        await #expect(throws: PDFAttachmentsInLibrary.Failure.tooLarge) {
            try await PDFAttachmentsInLibrary.extract(listing.attachments[0], store: store, into: url.appendingPathComponent("out"))
        }
    }

    /// An attachment whose original's author keeps its contents in is not
    /// written out. (The original is asked again when writing; no PDF with
    /// both attachments and an author's limits can be made here, since
    /// PDFKit drops attachments when it writes the limits.)
    @Test func anAttachmentTheAuthorKeepsInIsNotWrittenOut() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await document(store, report, pages: [0])
        var attachment = try #require(await PDFAttachmentsInLibrary.list(in: pages, store: store).attachments.first)
        attachment.mayCopy = false
        await #expect(throws: PDFAttachmentsInLibrary.Failure.notAllowed) {
            try await PDFAttachmentsInLibrary.extract(attachment, store: store, into: url.appendingPathComponent("out"))
        }
    }
}
