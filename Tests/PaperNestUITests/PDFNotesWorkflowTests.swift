import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// Comments → Make File's Notes Editable, for a PDF imported before notes
/// were taken in at import, as the document's model does it: the count the
/// row shows, the notes made, the page drawn again without the file's icons,
/// and one undo and redo for the whole document.
@MainActor @Suite(.serialized) struct PDFNotesWorkflowTests {
    private func settled(_ model: DocumentModel) async throws {
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!model.isChangingNotebookPage)
    }

    private func flags(_ store: LibraryStore, _ item: ItemID, until wanted: [Bool]) async throws -> [Bool] {
        var now = try await store.pages(of: item).map(\.pdfNotesTakenIn)
        for _ in 0..<100 where now != wanted {
            try await Task.sleep(for: .milliseconds(20))
            now = try await store.pages(of: item).map(\.pdfNotesTakenIn)
        }
        return now
    }

    @Test func aDocumentFromBeforeHasItsNotesMadeEditableAndUndoneAsOne() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let store = env.store
        // As an older build imported it: the file's notes left to it.
        let data = SyntheticDocuments.notesPDF(pages: [
            (text: "Quarterly report", notes: [
                SyntheticNote("Check the total", rect: CGRect(x: 300, y: 400, width: 24, height: 24)),
                SyntheticNote("And the date", rect: CGRect(x: 100, y: 120, width: 24, height: 24)),
            ], freeText: nil),
            (text: "Second page", notes: [SyntheticNote("Page two", rect: CGRect(x: 200, y: 200, width: 24, height: 24))],
             freeText: nil),
        ])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Report.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: (0..<2).map {
            LibraryStore.NewPage(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let model = DocumentModel(itemID: item.id, session: session)
        await model.load()
        let before = try #require(model.pages.first)
        #expect(await model.pdfNotesWaiting() == 3, "the row counts the whole document's notes")

        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        #expect(try await model.takeInPDFNotes(undoManager: undo) == 2)
        undo.endUndoGrouping()
        #expect(model.pages.map(\.pdfNotesTakenIn) == [true, true], "the model shows the pages as stored")
        #expect(try await model.comments(on: before.id).compactMap(\.commentText) == ["Check the total", "And the date"])
        #expect(await model.pdfNotesWaiting() == 0, "the row goes")
        #expect(undo.undoActionName == L10n.pdfNotesUndoAction)
        // The page is drawn again, without the file's icons, though its revision is the same.
        let after = try #require(model.pages.first)
        #expect(after.revision == before.revision)
        #expect(ThumbnailCache.Key(after, pixelSize: 512) != ThumbnailCache.Key(before, pixelSize: 512))

        undo.undo()
        try await settled(model)
        #expect(try await flags(store, item.id, until: [false, false]) == [false, false])
        #expect(try await model.comments(on: before.id).isEmpty)
        #expect(await model.pdfNotesWaiting() == 3, "given back, the notes are waiting again")

        undo.redo()
        try await settled(model)
        #expect(try await flags(store, item.id, until: [true, true]) == [true, true])
        #expect(try await model.comments(on: before.id).compactMap(\.commentText) == ["Check the total", "And the date"])
        #expect(model.pages.map(\.pdfNotesTakenIn) == [true, true])
    }

    /// A document whose notes are all taken in, or that never had any, offers nothing.
    @Test func nothingIsOfferedWhenNothingIsWaiting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let id = try await LibraryModel(session: session).createNotebook(named: "Notes", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        #expect(await model.pdfNotesWaiting() == 0)
        #expect(try await model.takeInPDFNotes(undoManager: UndoManager()) == 0)
    }
}
