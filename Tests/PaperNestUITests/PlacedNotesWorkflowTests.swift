import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
@testable import PaperNestUI

/// Notes placed at a spot, as the document screen drives them: a tap on the
/// page after Place on Page opens a draft there, Move takes the next tap with
/// the words as edited, a drag moves a note, and each is undone as one.
@MainActor @Suite(.serialized) struct PlacedNotesWorkflowTests {
    private struct Fixture {
        let root: URL
        let session: LibrarySession
        let model: DocumentModel
        let pageID: PageID
        let undo: UndoManager
    }

    private func fixture() async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let id = try await LibraryModel(session: session).createNotebook(named: "Notes", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let undo = UndoManager()
        undo.groupsByEvent = false
        return Fixture(root: root, session: session, model: model, pageID: try #require(model.selectedPageID), undo: undo)
    }

    private func settled(_ model: DocumentModel) async throws {
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!model.isChangingNotebookPage)
    }

    private func grouped(_ undo: UndoManager, _ work: () async throws -> Void) async throws {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        try await work()
    }

    @Test func aTapAfterPlaceOnPageOpensANoteThereAndSavesItWithItsWords() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        f.model.notePlacement = .newNote(on: f.pageID)
        let draft = try #require(await f.model.finishPlacement(on: f.pageID, at: CommentSpot(x: 120, y: 200), undoManager: f.undo))
        #expect(f.model.notePlacement == nil, "the page goes back to the tool in hand")
        #expect(draft.isPlaced && draft.spot == CommentSpot(x: 120, y: 200))
        #expect(try await f.model.comments(on: f.pageID).isEmpty, "nothing is saved before the words are")

        draft.text = "  Sign here "
        try await grouped(f.undo) { #expect(await draft.save()) }
        let note = try #require(try await f.model.comments(on: f.pageID).first)
        #expect(note.commentText == "Sign here" && note.commentSpot == CommentSpot(x: 120, y: 200))
        #expect(f.model.selectedPageObjects.contains { $0.id == note.id && $0.commentSpot != nil }, "shown on the page")

        f.undo.undo()
        try await settled(f.model)
        #expect(try await f.model.comments(on: f.pageID).isEmpty)
    }

    @Test func aTapOnAnotherPageIsNotTheNotesSpot() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let elsewhere = PageID.make()
        f.model.notePlacement = .newNote(on: elsewhere)
        #expect(await f.model.finishPlacement(on: f.pageID, at: CommentSpot(x: 1, y: 1), undoManager: f.undo) == nil)
        #expect(f.model.notePlacement == .newNote(on: elsewhere))
    }

    /// Place on Page from the comment editor, undone as one. Words typed and
    /// not saved hold it back: the wait for a tap can end in Cancel, which
    /// would drop them.
    @Test func placingAWholePageCommentWaitsForSavedWords() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try await f.model.setComment(on: f.pageID, replacing: nil, text: "About the page", undoManager: nil)
        let comment = try #require(try await f.model.comments(on: f.pageID).first)
        let draft = PageCommentDraft(model: f.model, pageID: f.pageID, original: comment, undoManager: f.undo)
        #expect(!draft.isPlaced)
        draft.text = "About this line"
        #expect(draft.hasUnsavedWords)
        #expect(!draft.beginPlacing())
        #expect(f.model.notePlacement == nil)
        draft.text = " About the page "
        #expect(!draft.hasUnsavedWords, "spaces around the words are not a change")
        #expect(draft.beginPlacing())
        #expect(f.model.notePlacement == NotePlacement(pageID: f.pageID, comment: comment))

        try await grouped(f.undo) {
            #expect(await f.model.finishPlacement(on: f.pageID, at: CommentSpot(x: 300, y: 400), undoManager: f.undo) == nil)
        }
        var note = try #require(try await f.model.comments(on: f.pageID).first)
        #expect(note.commentText == "About the page" && note.commentSpot == CommentSpot(x: 300, y: 400))

        f.undo.undo()
        try await settled(f.model)
        note = try #require(try await f.model.comments(on: f.pageID).first)
        #expect(note.commentText == "About the page" && note.commentSpot == nil)
    }

    @Test func aDraggedNoteMovesAndUndoPutsItBack() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try await f.model.setComment(on: f.pageID, replacing: nil, text: "Here", spot: CommentSpot(x: 50, y: 60), undoManager: nil)
        let placed = try #require(try await f.model.comments(on: f.pageID).first)
        try await grouped(f.undo) {
            #expect(await f.model.pinComment(placed, text: "Here", at: CommentSpot(x: 250, y: 360), undoManager: f.undo))
        }
        #expect(try await f.model.comments(on: f.pageID).first?.commentSpot == CommentSpot(x: 250, y: 360))
        f.undo.undo()
        try await settled(f.model)
        #expect(try await f.model.comments(on: f.pageID).first?.commentSpot == CommentSpot(x: 50, y: 60))
        f.undo.redo()
        try await settled(f.model)
        #expect(try await f.model.comments(on: f.pageID).first?.commentSpot == CommentSpot(x: 250, y: 360))
    }

    /// Moved in another window meanwhile: the stale drop is refused and said,
    /// and the note stays where the other window put it.
    @Test func aStaleDropIsRefusedAndSaid() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let env = try #require(f.session.environment)
        try await f.model.setComment(on: f.pageID, replacing: nil, text: "Here", spot: CommentSpot(x: 50, y: 60), undoManager: nil)
        let stale = try #require(try await f.model.comments(on: f.pageID).first)
        _ = try await env.store.setPageComment(on: f.pageID, replacing: stale, text: "Here", spot: CommentSpot(x: 70, y: 80))
        #expect(!(await f.model.pinComment(stale, text: "Here", at: CommentSpot(x: 1, y: 1), undoManager: f.undo)))
        #expect(f.model.presentedError?.message == L10n.placedNoteChanged)
        #expect(try await f.model.comments(on: f.pageID).first?.commentSpot == CommentSpot(x: 70, y: 80))
        #expect(!f.undo.canUndo)
    }

    @Test func removeFromPageKeepsTheCommentForTheWholePage() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try await f.model.setComment(on: f.pageID, replacing: nil, text: "Here", spot: CommentSpot(x: 50, y: 60), undoManager: nil)
        let placed = try #require(try await f.model.comments(on: f.pageID).first)
        let draft = PageCommentDraft(model: f.model, pageID: f.pageID, original: placed, undoManager: nil)
        #expect(draft.isPlaced)
        #expect(await draft.save(unpinning: true))
        let note = try #require(try await f.model.comments(on: f.pageID).first)
        #expect(note.commentText == "Here" && note.commentSpot == nil)
    }

    /// New words for a placed note leave it where it is; saved as a second
    /// comment after a conflict, it goes where the original was.
    @Test func editingKeepsTheSpotAndSaveAsNewGoesToTheSameSpot() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let env = try #require(f.session.environment)
        try await f.model.setComment(on: f.pageID, replacing: nil, text: "Here", spot: CommentSpot(x: 50, y: 60), undoManager: nil)
        let placed = try #require(try await f.model.comments(on: f.pageID).first)
        let edit = PageCommentDraft(model: f.model, pageID: f.pageID, original: placed, undoManager: nil)
        edit.text = "Here, please"
        #expect(await edit.save())
        let edited = try #require(try await f.model.comments(on: f.pageID).first)
        #expect(edited.commentText == "Here, please" && edited.commentSpot == CommentSpot(x: 50, y: 60))

        let mine = PageCommentDraft(model: f.model, pageID: f.pageID, original: edited, undoManager: nil)
        _ = try await env.store.setPageComment(on: f.pageID, replacing: edited, text: "Theirs")
        mine.text = "Mine"
        #expect(!(await mine.save()))
        #expect(mine.canSaveAsNew)
        #expect(await mine.save(asNew: true))
        let all = try await f.model.comments(on: f.pageID)
        #expect(Set(all.compactMap(\.commentText)) == ["Theirs", "Mine"])
        #expect(all.allSatisfy { $0.commentSpot == CommentSpot(x: 50, y: 60) })
    }

    /// The overlay's mapping: through a turned page shown at half size, a
    /// point of the view and its spot are the same place, and an icon is held
    /// whole on the page.
    @Test func theOverlaysMappingFollowsThePagesGeometry() {
        let geometry = PageGeometry(sourceSize: CGSize(width: 600, height: 800), rotation: .clockwise90)
        let pageToView = CGAffineTransform(scaleX: 0.5, y: 0.5)
        let size = CGSize(width: 400, height: 300)
        let spot = PlacedNotesOverlay.spot(at: CGPoint(x: 100, y: 150), geometry: geometry, pageToView: pageToView)
        #expect(spot.isValid(in: geometry.sourceSize))
        let back = PlacedNotesOverlay.center(of: spot, geometry: geometry, pageToView: pageToView, in: size)
        #expect(abs(back.x - 100) < 0.001 && abs(back.y - 150) < 0.001)
        // The source's top-left corner is the turned page's top-right: the
        // icon is drawn just inside it.
        let corner = PlacedNotesOverlay.center(of: CommentSpot(x: 0, y: 0), geometry: geometry, pageToView: pageToView, in: size)
        #expect(corner == CGPoint(x: 400 - PlacedNotesOverlay.side / 2, y: PlacedNotesOverlay.side / 2))
    }
}
