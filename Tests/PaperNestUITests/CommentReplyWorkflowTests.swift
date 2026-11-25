import Foundation
import Testing
import PaperNestCore
@testable import PaperNestUI

/// Replies through the comment editor's draft: each saved straight away as
/// its own undo step, and the comment's own words typed before or after a
/// reply still saved over the comment as it now is, with no conflict.
@MainActor @Suite(.serialized) struct CommentReplyWorkflowTests {
    private func fixture() async throws -> (URL, DocumentModel, PageID) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let id = try await LibraryModel(session: session).createNotebook(named: "Replies", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        return (root, model, try #require(model.selectedPageID))
    }

    @Test func aReplyThenNewWordsForTheCommentBothSave() async throws {
        let (root, model, pageID) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let undo = UndoManager()
        try await model.setComment(on: pageID, replacing: nil, text: "Check the total", undoManager: undo)
        let saved = try #require(try await model.comments(on: pageID).first)

        let draft = PageCommentDraft(model: model, pageID: pageID, original: saved, undoManager: undo)
        draft.text = "Check the totals"   // typed, not yet saved
        #expect(await draft.saveReply(nil, text: "Agreed, fixed it") == nil)
        #expect(draft.replies.map(\.text) == ["Agreed, fixed it"])
        #expect(draft.text == "Check the totals" && draft.hasUnsavedWords, "the words typed above were kept")
        // Saved against the comment as it now is: no conflict, the reply kept.
        #expect(await draft.save())
        #expect(!draft.failed)
        let now = try #require(try await model.comments(on: pageID).first)
        #expect(now.commentText == "Check the totals" && now.commentReplies.map(\.text) == ["Agreed, fixed it"])
    }

    @Test func eachReplyIsAnUndoStepOfItsOwn() async throws {
        let (root, model, pageID) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try await model.setComment(on: pageID, replacing: nil, text: "Question", undoManager: undo)
        undo.endUndoGrouping()
        let question = try #require(try await model.comments(on: pageID).first)
        let draft = PageCommentDraft(model: model, pageID: pageID, original: question, undoManager: undo)
        undo.beginUndoGrouping()
        #expect(await draft.saveReply(nil, text: "First answer") == nil)
        undo.endUndoGrouping()
        let first = try #require(draft.replies.first)
        undo.beginUndoGrouping()
        #expect(await draft.saveReply(first.id, text: "First answer, corrected") == nil)
        undo.endUndoGrouping()
        undo.beginUndoGrouping()
        #expect(await draft.saveReply(first.id, text: nil) == nil)
        undo.endUndoGrouping()
        #expect(try await model.comments(on: pageID).first?.commentReplies.isEmpty == true)

        undo.undo()
        try await settled(model)
        #expect(try await model.comments(on: pageID).first?.commentReplies.map(\.text) == ["First answer, corrected"])
        undo.undo()
        try await settled(model)
        #expect(try await model.comments(on: pageID).first?.commentReplies.map(\.text) == ["First answer"])
        undo.undo()
        try await settled(model)
        let back = try #require(try await model.comments(on: pageID).first)
        #expect(back.commentText == "Question" && back.commentReplies.isEmpty)
    }

    @Test func aReplyRefusedSaysWhy() async throws {
        let (root, model, pageID) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try await model.setComment(on: pageID, replacing: nil, text: "Question", undoManager: nil)
        let stale = try #require(try await model.comments(on: pageID).first)
        try await model.setComment(on: pageID, replacing: stale, text: "Changed elsewhere", undoManager: nil)
        let draft = PageCommentDraft(model: model, pageID: pageID, original: stale, undoManager: nil)
        #expect(await draft.saveReply(nil, text: "Late") == L10n.commentChanged)
        let current = try #require(try await model.comments(on: pageID).first)
        let fresh = PageCommentDraft(model: model, pageID: pageID, original: current, undoManager: nil)
        #expect(await fresh.saveReply(nil, text: String(repeating: "x", count: CommentReply.maximumLength + 1))
            == L10n.commentReplyLimit)
    }

    private func settled(_ model: DocumentModel) async throws {
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!model.isChangingNotebookPage)
    }
}
