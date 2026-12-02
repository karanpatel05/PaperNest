import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackUI

/// Today's date and a printed name with a signature, as the Sign panel's
/// draft drives them: the name starts as the signature's, the lines are
/// placed with the ink and undone with it in one step, and a turned page
/// takes none.
@MainActor @Suite(.serialized) struct SignatureCaptionWorkflowTests {
    private func fixture() async throws -> (URL, LibrarySession, DocumentModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Captions-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let id = try await LibraryModel(session: session).createNotebook(named: "Lease", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let ink = [InkStroke(tool: .pen, color: .black, width: 2, points: [InkPoint(x: 0, y: 20), InkPoint(x: 100, y: 0)])]
        try await session.environment?.store.saveSignature(try #require(SavedSignature(name: "Ana Ruiz", capturing: ink)))
        return (root, session, model)
    }

    private func settled(_ model: DocumentModel) async throws {
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func theDateAndNameArePlacedWithTheSignatureAndUndoneWithIt() async throws {
        let (root, session, model) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = try #require(model.selectedPage)
        let draft = SignatureDraft(model: model, page: page)
        await draft.load()
        #expect(draft.printedName == "Ana Ruiz", "the name starts as the signature's")
        #expect(draft.captions.isEmpty && draft.canAddCaptions)
        draft.addsDate = true
        draft.addsName = true
        #expect(draft.captions == ["Ana Ruiz", draft.today])

        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        #expect(await draft.place(undoManager: undo))
        undo.endUndoGrouping()
        let store = try #require(session.environment?.store)
        let objects = try await store.objects(on: page.id)
        let words = objects.compactMap { object -> String? in if case .text(let box) = object.payload { box.text } else { nil } }
        #expect(words == ["Ana Ruiz", Date().formatted(date: .long, time: .omitted)])
        #expect(objects.count == 3)

        undo.undo()
        try await settled(model)
        #expect(try await store.objects(on: page.id).isEmpty, "one undo takes the signature and its lines away")
    }

    @Test func aTurnedPageTakesNoLines() async throws {
        let (root, session, model) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try #require(session.environment?.store)
        let turned = try await store.updateTransform(try #require(model.selectedPageID), to: PageTransform(rotation: .clockwise90))
        await model.load()
        let draft = SignatureDraft(model: model, page: turned)
        await draft.load()
        draft.addsDate = true
        draft.addsName = true
        #expect(!draft.canAddCaptions && draft.captions.isEmpty)
        #expect(await draft.place(undoManager: nil))
        #expect(try await store.objects(on: turned.id).count == 1, "the signature alone")
    }
}
