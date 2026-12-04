import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// Read Only in the document's model: read from the library on the first
/// load, written there before the window changes, the last choice kept, and
/// never told to sync.
@MainActor @Suite struct ReadOnlyDocumentTests {
    private func notebook() async throws -> (LibrarySession, AppEnvironment, ItemID, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackReadOnly-\(UUID())")
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))]
        let item = try await env.store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        return (session, env, item.id, directory)
    }

    @Test func aDocumentLeftReadOnlyOpensReadOnly() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fresh = DocumentModel(itemID: id, session: session)
        await fresh.load()
        #expect(!fresh.isReadOnly, "opens for editing until it is locked")

        await fresh.setReadOnly(true)
        #expect(fresh.isReadOnly)
        #expect(try await env.store.isReadOnly(id), "remembered by the time the window shows it")

        let reopened = DocumentModel(itemID: id, session: session)
        await reopened.load()
        #expect(reopened.isReadOnly, "left read only, opened read only")

        await reopened.setReadOnly(false)
        #expect(try await !env.store.isReadOnly(id))
        let again = DocumentModel(itemID: id, session: session)
        await again.load()
        #expect(!again.isReadOnly)
    }

    /// A later load (sync brought a change) leaves the window's choice alone.
    @Test func onlyTheFirstLoadReadsIt() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        try await env.store.setReadOnly(true, for: id)
        await model.load()
        #expect(!model.isReadOnly)
    }

    /// On and off at once: the library and the window both end off.
    @Test func theLastChoiceWins() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let on = Task { await model.setReadOnly(true) }
        let off = Task { await model.setReadOnly(false) }
        await on.value
        await off.value
        #expect(!model.isReadOnly)
        #expect(try await !env.store.isReadOnly(id))
    }

    /// Device state, not an edit: with sync on nothing is queued for
    /// iCloud, but the screens reload, so the library's Rename follows it.
    @Test func lockingQueuesNothingButTheScreensReload() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await env.store.syncSetEnabled(true)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let queued = try await env.store.syncPendingKeys().map(\.key)
        var token = session.changeToken
        await model.setReadOnly(true)
        #expect(session.changeToken != token, "the library is not told to reload")
        token = session.changeToken
        await model.setReadOnly(false)
        #expect(session.changeToken != token)
        #expect(try await env.store.syncPendingKeys().map(\.key) == queued, "queued for iCloud")
    }

    // MARK: - Everything locked except reading (owner, 2026-12-03)

    /// Read only, the model writes nothing to the document: a rotation, a
    /// new page and a rename are refused, and nothing tells sync. Editing
    /// allowed again, they work.
    @Test func theModelRefusesEditsWhileReadOnly() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let page = try #require(model.pages.first)
        await model.setReadOnly(true)
        let token = session.changeToken

        await model.rotate(clockwise: true, undoManager: nil)
        try await model.appendNotebookPage(after: page.id, undoManager: nil)
        await model.rename(to: "Chemistry")
        #expect(try await env.store.pages(of: id).map(\.transform) == [page.transform], "not rotated")
        #expect(try await env.store.pages(of: id).count == 1, "no page added")
        #expect(try await env.store.item(id)?.name == "Biology", "not renamed")
        #expect(session.changeToken == token)
        #expect(model.presentedError == nil, "refused quietly, not as a failed save")

        await model.setReadOnly(false)
        await model.rotate(clockwise: true, undoManager: nil)
        #expect(try await env.store.pages(of: id).first?.transform != page.transform, "rotated once editing is allowed")
    }

    /// The Mac's Edit menu and the iPad's three-finger swipe reach undo
    /// without the editor's buttons: turning Read Only on clears this
    /// document's history, so there is nothing for them to undo.
    @Test func readOnlyClearsTheDocumentsUndoHistory() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let undo = UndoManager()
        await model.rotate(clockwise: true, undoManager: undo)
        let rotated = try #require(try await env.store.pages(of: id).first?.transform)
        #expect(undo.canUndo)
        let before = model.historyRevision
        await model.setReadOnly(true, undoManager: undo)
        #expect(!undo.canUndo, "the rotation can still be undone while read only")
        #expect(model.historyRevision != before, "Undo's button is not told")
        await model.setReadOnly(false, undoManager: undo)
        #expect(!undo.canUndo)
        #expect(try await env.store.pages(of: id).first?.transform == rotated, "the edit itself stays")
    }

    /// A document's deck while it is read only: cards are studied, not made,
    /// edited or deleted; the deck follows the document as it changes.
    @Test func aReadOnlyDocumentsCardsAreStudiedNotEdited() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let deck = FlashcardDeck(document: model)
        #expect(deck.editsCards)
        #expect(await deck.add(front: "Cell", back: "Unit of life"))
        let card = try #require(deck.cards.first)

        await model.setReadOnly(true)
        #expect(!deck.editsCards)
        #expect(await !deck.add(front: "Osmosis", back: ""))
        #expect(await !deck.update(card, front: "Cell", back: "Changed"))
        await deck.delete(card)
        let kept = try await env.store.flashcards(of: id)
        #expect(kept.map(\.id) == [card.id] && kept.first?.back == "Unit of life", "made, edited or deleted while read only")
        deck.problem = nil
        #expect(await deck.review(card, grade: .good), "studying stays allowed")
        #expect(try await env.store.flashcards(of: id).first?.schedule.reviews == 1)

        await model.setReadOnly(false)
        #expect(deck.editsCards)
        #expect(await deck.add(front: "Osmosis", back: ""))
    }

    /// Add Pages from files asks before each file: once the document is
    /// read only, the rest are not added.
    @Test func addPagesStopsOnceTheDocumentIsReadOnly() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackReadOnlyAdd-\(UUID())")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: files) }
        let first = files.appendingPathComponent("One.pdf"), second = files.appendingPathComponent("Two.pdf")
        try SyntheticDocuments.textPDF(pages: ["One"]).write(to: first)
        try SyntheticDocuments.textPDF(pages: ["Two"]).write(to: second)
        let library = LibraryModel(session: session)

        var asked = 0
        await library.importFiles([first, second], into: id, canAddPages: { asked += 1; return asked < 2 })
        #expect(try await env.store.pages(of: id).count == 2, "the second file went in after Read Only came on")
        await library.importFiles([first], into: id, canAddPages: { false })
        #expect(try await env.store.pages(of: id).count == 2)
    }

    /// A deck opened from the library (no document screen) is locked the
    /// same way when its document is read only: no card made, edited or
    /// deleted, a review kept; unlocked, it edits again once it reads the
    /// cards again.
    @Test func aDeckOpenedFromTheLibraryIsLockedWhileItsDocumentIsReadOnly() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let card = try await env.store.addFlashcard(front: "Cell", back: "Unit of life", to: id)
        try await env.store.setReadOnly(true, for: id)
        let deck = FlashcardDeck(itemID: id, store: env.store, changed: { session.didChange() })
        await deck.refresh()
        #expect(deck.itemIsReadOnly && !deck.editsCards)
        #expect(await !deck.add(front: "Osmosis", back: ""))
        #expect(await !deck.update(card, front: "Cell", back: "Changed"))
        await deck.delete(card)
        #expect(try await env.store.flashcards(of: id).map(\.back) == ["Unit of life"])
        deck.problem = nil
        #expect(await deck.review(try #require(deck.cards.first), grade: .good), "studying stays allowed")

        try await env.store.setReadOnly(false, for: id)
        await deck.refresh()
        #expect(deck.editsCards)
        #expect(await deck.add(front: "Osmosis", back: ""))
    }
}
