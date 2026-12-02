import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackImport

/// Finding the notes a document imported before notes were taken in still
/// leaves to its file: each original read once, the pages already taken in
/// and the files not on this device passed over.
@Suite struct PDFNotesInLibraryTests {
    private func library() throws -> (URL, LibraryStore) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDFNotesLibrary-\(UUID().uuidString)")
        return (url, try LibraryStore(directory: url))
    }

    private let report = SyntheticDocuments.notesPDF(pages: [
        (text: "Quarterly report", notes: [
            SyntheticNote("Check the total", rect: CGRect(x: 100, y: 600, width: 20, height: 20), author: "Ana"),
            SyntheticNote("Agreed, fixed it", rect: CGRect(x: 100, y: 600, width: 20, height: 20), author: "Ben", replyTo: 0),
            SyntheticNote("Révisez la date", rect: CGRect(x: 400, y: 200, width: 24, height: 24)),
        ], freeText: "A typed box"),
        (text: "Second page", notes: [], freeText: nil),
        (text: "Third page", notes: [SyntheticNote("On page three", rect: CGRect(x: 300, y: 400, width: 24, height: 24))], freeText: nil),
    ])

    /// The document as an older build imported it: the file's notes left to it.
    private func importedBefore(_ store: LibraryStore, takenIn: Set<Int> = []) async throws -> (LibraryItem, [Page]) {
        let asset = try store.assets.store(report, kind: .pdf, originalFilename: "Report.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: (0..<3).map {
            LibraryStore.NewPage(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0),
                                 pdfNotesTakenIn: takenIn.contains($0))
        }, assets: [asset])
        return (item, try await store.pages(of: item.id))
    }

    @Test func theNotesStillLeftToTheFileAreFoundWhereTheirIconsSit() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let (item, pages) = try await importedBefore(store, takenIn: [2])

        let found = await PDFNotesInLibrary.waiting(in: pages, store: store)
        #expect(found.map(\.pageID) == [pages[0].id], "page 2 has no notes; page 3's are taken in already")
        let first = try #require(found.first)
        #expect(first.notes.map(\.text) == ["Check the total", "Révisez la date"])
        #expect(first.notes.map { $0.replies.map(\.text) } == [["Agreed, fixed it"], []])
        #expect(first.notes.map(\.spot) == [CommentSpot(x: 110, y: 792 - 610), CommentSpot(x: 412, y: 792 - 212)])
        guard case .pdfPage(let asset, let index) = pages[0].content else { Issue.record("not a PDF page"); return }
        #expect(first.asset == asset && first.index == index)

        // Taken in, nothing is left waiting.
        let change = try await store.takeInPDFNotes(found, in: item.id)
        #expect(change.pages == [pages[0].id])
        let now = try await store.pages(of: item.id)
        #expect(await PDFNotesInLibrary.waiting(in: now, store: store).isEmpty)
        // Given back, they are waiting again.
        try await store.revertPDFNotesTakeIn(change)
        let givenBack = try await store.pages(of: item.id)
        #expect(await PDFNotesInLibrary.waiting(in: givenBack, store: store) == found)
    }

    /// A file that is not on this device is passed over, not an error.
    @Test func aFileNotOnThisDeviceIsPassedOver() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let (_, pages) = try await importedBefore(store)
        guard case .pdfPage(let asset, _) = pages[0].content else { Issue.record("not a PDF page"); return }
        try FileManager.default.removeItem(at: try await store.originalURL(for: asset))
        #expect(await PDFNotesInLibrary.waiting(in: pages, store: store).isEmpty)
    }

    /// Pages that are not a PDF's have no file notes to find.
    @Test func otherPagesHaveNone() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let notebook = try await store.createItem(kind: .notebook, name: "Notes", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined)),
        ], assets: [])
        let pages = try await store.pages(of: notebook.id)
        #expect(await PDFNotesInLibrary.waiting(in: pages, store: store).isEmpty)
    }
}
