import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
@testable import PaperNestUI

/// A measurement as the measure bar saves it: its marks in one write, its
/// label at the chosen scale, one undo step.
@MainActor @Suite(.serialized) struct MeasureWorkflowTests {
    private func fixture() async throws -> (URL, LibraryStore, DocumentModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MeasureWorkflow-\(UUID())")
        let library = LibrarySession(libraryURL: root)
        await library.bootstrap()
        let store = try #require(library.environment?.store)
        let item = try await store.createItem(kind: .document, name: "Plan", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .template(.blank)),
        ], assets: [])
        let model = DocumentModel(itemID: item.id, session: library)
        await model.load()
        return (root, store, model)
    }

    private let plan = MeasureScale(paperLength: 1, paperUnit: .inches, realLength: 10, realUnit: .feet)
    private let red = RGBAColor(red: 0.8, green: 0.1, blue: 0.1)

    @Test func aDistanceIsSavedWithItsLabelAndOneUndoTakesItAway() async throws {
        let (root, store, model) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = try #require(model.selectedPage)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        // 2.5 inches on paper: 25 ft at 1 in = 10 ft.
        try await model.addMeasurement(.distance, points: [CGPoint(x: 100, y: 300), CGPoint(x: 280, y: 300)],
                                       scale: plan, color: red, on: page, undoManager: undo,
                                       locale: Locale(identifier: "en_US"))
        undo.endUndoGrouping()
        let objects = try await store.objects(on: page.id)
        #expect(objects.filter { $0.payload.kind == "ink" }.count == 3)
        let labels = objects.compactMap { object -> String? in if case .text(let box) = object.payload { box.text } else { nil } }
        #expect(labels.count == 1)
        #expect(labels.first?.contains("25") == true && labels.first?.contains("ft") == true, "\(labels)")
        #expect(undo.undoActionName == L10n.measure)
        undo.undo()
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try await store.objects(on: page.id).isEmpty)
    }

    @Test func anAreaIsLabelledInSquareUnits() async throws {
        let (root, store, model) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = try #require(model.selectedPage)
        // 1 in × 1.5 in on paper: 10 ft × 15 ft = 150 ft².
        let corners = [CGPoint(x: 100, y: 100), CGPoint(x: 172, y: 100), CGPoint(x: 172, y: 208), CGPoint(x: 100, y: 208)]
        try await model.addMeasurement(.area, points: corners, scale: plan, color: red, on: page, undoManager: nil,
                                       locale: Locale(identifier: "en_US"))
        let label = try await store.objects(on: page.id).compactMap { object -> String? in
            if case .text(let box) = object.payload { box.text } else { nil }
        }.first
        #expect(label?.contains("150") == true, "\(label ?? "")")
    }

    @Test func tooFewPointsOrABadScaleSaveNothing() async throws {
        let (root, store, model) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let page = try #require(model.selectedPage)
        await #expect(throws: StoreError.invalidPlacement) {
            try await model.addMeasurement(.area, points: [CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 5)], scale: plan,
                                           color: red, on: page, undoManager: nil)
        }
        let broken = MeasureScale(paperLength: 0, paperUnit: .inches, realLength: 10, realUnit: .feet)
        await #expect(throws: StoreError.invalidPlacement) {
            try await model.addMeasurement(.distance, points: [CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 5)], scale: broken,
                                           color: red, on: page, undoManager: nil)
        }
        #expect(try await store.objects(on: page.id).isEmpty)
    }
}
