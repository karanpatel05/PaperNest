import Foundation
import Testing
import PaperTackCore
@testable import PaperTackUI

/// A callout placed and edited through the inline text session: the tap is
/// its point, its words open beside it, and both survive being saved,
/// edited again and moved; an ordinary text box is placed as before.
@MainActor @Suite(.serialized) struct CalloutWorkflowTests {
    private func fixture() async throws -> (URL, DocumentModel, Page) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let id = try await LibraryModel(session: session).createNotebook(named: "Callouts", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        return (root, model, try #require(model.selectedPage))
    }

    private func saved(_ model: DocumentModel) -> [TextBox] {
        model.selectedPageObjects.compactMap { if case .text(let box) = $0.payload { box } else { nil } }
    }

    @Test func aCalloutIsPlacedSavedAndItsPointMoved() async throws {
        let (root, model, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let session = InlineTextSession(model: model)
        session.placesCallout = true
        session.isPlacing = true
        let spot = CGPoint(x: 200, y: 400)
        session.beginNew(on: page, at: spot, sourceToView: .identity)
        let box = try #require(session.box)
        #expect(box.callout == spot)
        #expect(box.frame == Callout.frame(pointingAt: spot, size: box.frame.size, page: page.sourceSize))
        #expect(!session.placesCallout && !session.isPlacing, "one callout a tap")

        session.change { $0.text = "Look here" }
        #expect(await session.finish(undoManager: nil))
        #expect(saved(model).map(\.callout) == [spot], "the point survives being saved")

        // Edited again: its point moved, its words changed.
        let object = try #require(model.selectedPageObjects.first)
        session.select(object, on: try #require(model.selectedPage))
        session.change { $0.callout = CGPoint(x: 120, y: 600); $0.text = "Look here, please" }
        #expect(await session.finish(undoManager: nil))
        #expect(saved(model).map(\.callout) == [CGPoint(x: 120, y: 600)])
        #expect(saved(model).map(\.text) == ["Look here, please"])
    }

    @Test func anOrdinaryTextBoxHasNoPoint() async throws {
        let (root, model, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let session = InlineTextSession(model: model)
        session.isPlacing = true
        session.beginNew(on: page, at: CGPoint(x: 100, y: 100), sourceToView: .identity)
        session.change { $0.text = "Plain" }
        #expect(await session.finish(undoManager: nil))
        #expect(saved(model).map(\.callout) == [nil])
    }
}
