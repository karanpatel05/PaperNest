import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackUI

/// The Sign panel's initials, as its draft drives them: the switch shows the
/// saved ones of its kind, new ink is saved as the kind chosen (ink being
/// drawn survives the switch), initials start in their smaller box, and they
/// are placed as ink inside it.
@MainActor @Suite(.serialized) struct InitialsWorkflowTests {
    private struct Fixture {
        let root: URL
        let session: LibrarySession
        let model: DocumentModel
    }

    private func fixture() async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Initials-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let id = try await LibraryModel(session: session).createNotebook(named: "Lease", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        return Fixture(root: root, session: session, model: model)
    }

    private let ink = [InkStroke(tool: .pen, color: .black, width: 2, points: [InkPoint(x: 10, y: 10), InkPoint(x: 60, y: 40)])]

    @Test func theSwitchShowsTheSavedOnesOfItsKind() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let store = try #require(f.session.environment?.store)
        try await store.saveSignature(try #require(SavedSignature(name: "Mine", capturing: ink, createdAt: Date(timeIntervalSince1970: 1))))
        try await store.saveSignature(try #require(SavedSignature(name: "AR", kind: .initials, capturing: ink,
                                                                  createdAt: Date(timeIntervalSince1970: 2))))
        let draft = SignatureDraft(model: f.model, page: try #require(f.model.selectedPage))
        await draft.load()
        #expect(draft.kind == .signature && draft.shown.map(\.name) == ["Mine"] && draft.selected?.name == "Mine")
        #expect(draft.target == SignatureKind.signature.defaultPlacement)

        draft.choose(.initials)
        #expect(draft.shown.map(\.name) == ["AR"] && draft.selected?.name == "AR" && !draft.drawing)
        #expect(draft.target == SignatureKind.initials.defaultPlacement, "initials start in their own smaller box")
        draft.choose(.signature)
        #expect(draft.selected?.name == "Mine")
    }

    /// None saved yet: choosing initials starts a drawing, saved as initials.
    @Test func newInkIsSavedAsTheKindChosen() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let draft = SignatureDraft(model: f.model, page: try #require(f.model.selectedPage))
        await draft.load()
        draft.choose(.initials)
        #expect(draft.drawing && draft.shown.isEmpty)
        draft.name = "AR"
        draft.strokes = ink
        #expect(await draft.saveReusable())
        #expect(draft.selected?.kind == .initials)
        let stored = try #require(try await f.session.environment?.store.signatures())
        #expect(stored.map(\.kind) == [.initials])
    }

    /// Drawn as a signature, then switched: the ink stays, and is saved as
    /// initials.
    @Test func inkBeingDrawnSurvivesTheSwitch() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let draft = SignatureDraft(model: f.model, page: try #require(f.model.selectedPage))
        await draft.load()
        draft.name = "AR"
        draft.strokes = ink
        draft.choose(.initials)
        #expect(draft.drawing && draft.strokes == ink && draft.name == "AR")
        #expect(await draft.saveReusable())
        #expect(try await f.session.environment?.store.signatures().first?.kind == .initials)
    }

    /// Placed as ink inside the initials' box on the page.
    @Test func initialsArePlacedInsideTheirBox() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let page = try #require(f.model.selectedPage)
        let draft = SignatureDraft(model: f.model, page: page)
        await draft.load()
        draft.choose(.initials)
        draft.name = "AR"
        draft.strokes = ink
        #expect(await draft.saveReusable())
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        #expect(await draft.place(undoManager: undo))
        undo.endUndoGrouping()
        let objects = try #require(try await f.session.environment?.store.objects(on: page.id))
        let points = objects.flatMap { object -> [InkPoint] in if case .ink(let stroke) = object.payload { stroke.points } else { [] } }
        #expect(!points.isEmpty)
        let box = SignatureKind.initials.defaultPlacement.denormalized(in: page.geometry.pageSize)
        #expect(points.allSatisfy { box.insetBy(dx: -2, dy: -2).contains(CGPoint(x: $0.x, y: $0.y)) }, "ink outside \(box)")
    }
}
