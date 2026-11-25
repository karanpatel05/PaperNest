import Foundation
import Testing
import PaperNestCore
@testable import PaperNestUI

/// Filling a form printed flat through the document: a tick is one write and
/// one undo step, and words typed into a blank go in a box made for it.
@MainActor @Suite(.serialized) struct FieldFillWorkflowTests {
    private func fixture() async throws -> (URL, DocumentModel, Page) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let id = try await LibraryModel(session: session).createNotebook(named: "Form", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        return (root, model, try #require(model.selectedPage))
    }

    @Test func aTickIsOneWriteAndOneUndo() async throws {
        let (root, model, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let box = DetectedFormField(id: 0, kind: .checkbox, frame: CGRect(x: 72, y: 263, width: 10.5, height: 10.5))
        let place = box.placement
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try await model.placeFieldText(DetectedFormField.tick, on: page, frame: place.frame, fontSize: place.fontSize,
                                       undoManager: undo)
        undo.endUndoGrouping()
        let texts = model.selectedPageObjects.compactMap { object -> TextBox? in
            if case .text(let text) = object.payload { text } else { nil }
        }
        #expect(texts.map(\.text) == [DetectedFormField.tick])
        #expect(texts.first.map { box.isFilled(by: $0.frame) } == true)
        undo.undo()
        try await settled(model)
        #expect(model.selectedPageObjects.isEmpty, "Undo took the tick away")
    }

    @Test func typingInABlankStartsABoxMadeForIt() async throws {
        let (root, model, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let line = DetectedFormField(id: 0, kind: .text, frame: CGRect(x: 140, y: 123, width: 280, height: 22))
        let session = InlineTextSession(model: model)
        let place = line.placement
        session.beginNew(on: page, frame: place.frame, fontSize: place.fontSize, sourceToView: .identity)
        #expect(session.box?.frame == place.frame && session.box?.fontSize == place.fontSize)
        #expect(session.isEditing)
        // A second blank while the first is open is refused until the first is finished.
        session.beginNew(on: page, frame: CGRect(x: 0, y: 0, width: 50, height: 20), fontSize: 9, sourceToView: .identity)
        #expect(session.box?.frame == place.frame, "a session holds one box at a time")
    }

    private func settled(_ model: DocumentModel) async throws {
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!model.isChangingNotebookPage)
    }
}
