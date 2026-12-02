import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// A PDF's own notes made editable in a document imported before notes were
/// taken in at import: one write for the whole document, only for pages
/// still showing the paper the notes were read from, undone as one, and an
/// undo that every device follows.
@Suite struct PDFNotesTakeInStoreTests {
    private func pdfAsset(_ store: LibraryStore) throws -> AssetFileStore.StagedAsset {
        try store.assets.store(Data("%PDF-1.7 synthetic \(UUID().uuidString)".utf8), kind: .pdf, originalFilename: "Doc.pdf")
    }

    private func page(_ asset: AssetFileStore.StagedAsset, _ index: Int, takenIn: Bool = false) -> LibraryStore.NewPage {
        .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: index), pdfNotesTakenIn: takenIn)
    }

    private func found(_ page: Page, index: Int? = nil, _ texts: [String]) -> LibraryStore.PDFNotesFound {
        guard case .pdfPage(let asset, let pageIndex) = page.content else { fatalError("not a PDF page") }
        return .init(pageID: page.id, asset: asset, index: index ?? pageIndex, notes: texts.enumerated().map {
            PDFNote(text: $0.element, spot: CommentSpot(x: 100 + Double($0.offset) * 50, y: 200))
        })
    }

    @Test func notesAreTakenInOnlyForPagesStillShowingThePaperTheyWereReadFrom() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Old", pages: [
            page(asset, 0), page(asset, 1), page(asset, 2, takenIn: true),
        ], assets: [asset])
        let pages = try await store.pages(of: item.id)
        let other = try await store.createItem(kind: .document, name: "Other", pages: [page(asset, 0)], assets: [asset])
        let elsewhere = try #require(try await store.pages(of: other.id).first)

        let change = try await store.takeInPDFNotes([
            found(pages[0], ["Check the total", "And the date"]),
            found(pages[1], index: 5, ["Read from other paper"]),
            found(pages[2], ["Already taken in"]),
            found(elsewhere, ["Another document's page"]),
        ], in: item.id)

        #expect(change.pages == [pages[0].id])
        let comments = try await store.objects(on: pages[0].id)
        #expect(comments.map(\.commentText) == ["Check the total", "And the date"])
        #expect(comments.map(\.commentSpot) == [CommentSpot(x: 100, y: 200), CommentSpot(x: 150, y: 200)])
        #expect(change.comments == comments)
        let now = try await store.pages(of: item.id)
        #expect(now.map(\.pdfNotesTakenIn) == [true, false, true])
        #expect(now[0].revision == pages[0].revision, "comments and a flag: the page's paper and marks are unchanged")
        #expect(try await store.objects(on: pages[1].id).isEmpty)
        #expect(try await store.objects(on: pages[2].id).isEmpty)
        #expect(try await store.objects(on: elsewhere.id).isEmpty)
        #expect(try await store.page(elsewhere.id)?.pdfNotesTakenIn == false)

        // Nothing left to take in: an empty change, nothing written.
        let again = try await store.takeInPDFNotes([found(now[0], ["Check the total"])], in: item.id)
        #expect(again.pages.isEmpty && again.comments.isEmpty)
        #expect(try await store.objects(on: pages[0].id).count == 2)
    }

    @Test func undoGivesTheNotesBackToTheFileAndRedoTakesThemInAgain() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Old", pages: [page(asset, 0), page(asset, 1)], assets: [asset])
        let pages = try await store.pages(of: item.id)
        let change = try await store.takeInPDFNotes([found(pages[0], ["One"]), found(pages[1], ["Two", "Three"])], in: item.id)
        #expect(change.comments.count == 3)

        try await store.revertPDFNotesTakeIn(change)
        #expect(try await store.pages(of: item.id).map(\.pdfNotesTakenIn) == [false, false])
        #expect(try await store.objects(on: pages[0].id).isEmpty)
        #expect(try await store.objects(on: pages[1].id).isEmpty)

        try await store.reapplyPDFNotesTakeIn(change)
        #expect(try await store.pages(of: item.id).map(\.pdfNotesTakenIn) == [true, true])
        let restored = try await store.objects(on: pages[0].id) + store.objects(on: pages[1].id)
        #expect(restored == change.comments, "the same notes, under the same identities")

        try await store.revertPDFNotesTakeIn(change)
        // Given back, the notes can be taken in afresh.
        let afresh = try await store.takeInPDFNotes([found(pages[0], ["One"])], in: item.id)
        #expect(afresh.pages == [pages[0].id])
        #expect(try await store.page(pages[0].id)?.pdfNotesTakenIn == true)
    }

    /// Undo puts back exactly what was taken in, or refuses and changes nothing.
    @Test func undoAndRedoAreRefusedWhenTheNotesChangedSince() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Old", pages: [page(asset, 0)], assets: [asset])
        let first = try #require(try await store.pages(of: item.id).first)
        let change = try await store.takeInPDFNotes([found(first, ["One", "Two"])], in: item.id)

        _ = try await store.setPageComment(on: first.id, replacing: change.comments[0], text: "One, edited")
        await #expect(throws: StoreError.pageObjectsChanged) { try await store.revertPDFNotesTakeIn(change) }
        #expect(try await store.page(first.id)?.pdfNotesTakenIn == true)
        #expect(try await store.objects(on: first.id).compactMap(\.commentText) == ["One, edited", "Two"])

        // Given back here, then taken in again: the first change cannot come back on top.
        let objects = try await store.objects(on: first.id)
        _ = try await store.setPageComment(on: first.id, replacing: objects[0], text: "One")
        let current = try await store.objects(on: first.id)
        let edited = LibraryStore.PDFNotesTakeIn(itemID: item.id, pages: [first.id], comments: current)
        try await store.revertPDFNotesTakeIn(edited)
        _ = try await store.takeInPDFNotes([found(first, ["Again"])], in: item.id)
        await #expect(throws: StoreError.pageObjectsChanged) { try await store.reapplyPDFNotesTakeIn(change) }
        #expect(try await store.objects(on: first.id).compactMap(\.commentText) == ["Again"])
    }

    /// Notes given back go out as an explicit no, so every device draws the
    /// file's notes again; a record without the field still changes nothing.
    @Test func notesGivenBackTravelAsAnExplicitNo() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Old", pages: [page(asset, 0), page(asset, 1)], assets: [asset])
        let pages = try await store.pages(of: item.id)
        let never = try #require(try await store.syncSnapshot(SyncRecordKey(.page, pages[1].id.rawValue)))
        #expect(never.fields["pdfNotes"] == nil)

        let change = try await store.takeInPDFNotes([found(pages[0], ["One"])], in: item.id)
        let taken = try #require(try await store.syncSnapshot(SyncRecordKey(.page, pages[0].id.rawValue)))
        #expect(taken.int("pdfNotes") == 1)
        try await store.revertPDFNotesTakeIn(change)
        let givenBack = try #require(try await store.syncSnapshot(SyncRecordKey(.page, pages[0].id.rawValue)))
        #expect(givenBack.int("pdfNotes") == 0)

        // Arriving here: taken in, then given back, for the same paper.
        _ = try await store.testSyncWrite(taken)
        #expect(try await store.page(pages[0].id)?.pdfNotesTakenIn == true)
        var silent = taken
        silent.fields["pdfNotes"] = nil
        _ = try await store.testSyncWrite(silent)
        #expect(try await store.page(pages[0].id)?.pdfNotesTakenIn == true, "a build without the field changes nothing")
        _ = try await store.testSyncWrite(givenBack)
        #expect(try await store.page(pages[0].id)?.pdfNotesTakenIn == false)
        #expect(try await store.syncSnapshot(SyncRecordKey(.page, pages[0].id.rawValue))?.int("pdfNotes") == 0)
    }
}
