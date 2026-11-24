import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// Edit Text as the selection bar calls it: the selected words of a PDF page
/// replaced by a box in their own place over patches, one undo step, kept
/// through retyping, and the old words gone from the page's text.
@MainActor @Suite(.serialized) struct TextEditWorkflowTests {
    private struct Fixture {
        let root: URL
        let store: LibraryStore
        let model: DocumentModel
        let library: LibrarySession
    }

    private func fixture() async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TextEditWorkflow-\(UUID())")
        let library = LibrarySession(libraryURL: root)
        await library.bootstrap()
        let env = try #require(library.environment)
        let item = try await env.importer.importItem(.data(SyntheticDocuments.textPDF(pages: ["Keep this\nTotal due 40"]),
                                                           name: "Bill.pdf"))
        let model = DocumentModel(itemID: item.id, session: library)
        await model.load()
        return Fixture(root: root, store: env.store, model: model, library: library)
    }

    /// The boxes and text of the line holding `words`, as a selection would give them.
    private func selection(of words: String, _ f: Fixture) async throws -> (text: String, boxes: [NormalizedRect]) {
        let page = try #require(f.model.selectedPage)
        let layout = try await #require(f.library.environment?.renderer).textLayout(for: page)
        let line = try #require(layout.lines.first { $0.fragments.map(\.text).joined().contains(words) })
        let union = line.fragments.reduce(CGRect.null) { $0.union(CGRect(x: $1.box.x, y: $1.box.y, width: $1.box.width, height: $1.box.height)) }
        return (line.fragments.map(\.text).joined(separator: " "),
                [.exact(x: union.minX, y: union.minY, width: union.width, height: union.height)])
    }

    @Test func editTextCoversTheWordsAndOneUndoTakesItBack() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let page = try #require(f.model.selectedPage)
        let picked = try await selection(of: "due", f)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let object = try #require(try await f.model.editText(on: page, text: picked.text, lineBoxes: picked.boxes,
                                                             undoManager: undo))
        undo.endUndoGrouping()
        guard case .text(let box) = object.payload else { Issue.record("not a text box"); return }
        #expect(box.covers?.count == 1)
        #expect(box.text == picked.text)
        #expect(try await f.store.objects(on: page.id) == [object])
        #expect(undo.undoActionName == L10n.textEditAction)

        // Retyped in the editor, it still hides the old words.
        let current = try #require(f.model.selectedPage)
        var retyped = box
        retyped.text = "Total due 45"
        undo.beginUndoGrouping()
        let saved = try await f.model.saveInlineText(retyped, replacing: object, on: current, undoManager: undo)
        undo.endUndoGrouping()
        guard case .text(let after) = saved.payload else { Issue.record("not a text box"); return }
        #expect(after.covers == box.covers)
        let layout = try await #require(f.library.environment?.renderer).textLayout(for: #require(f.model.selectedPage))
        #expect(!layout.text.contains("40") && layout.text.contains("45") && layout.text.contains("Keep this"))

        undo.undo()
        try await settled(f.model)
        undo.undo()
        try await settled(f.model)
        #expect(try await f.store.objects(on: page.id).isEmpty, "undo left the edit on the page")
        #expect(f.model.presentedError == nil)
    }

    @Test func blankWordsOrNoLinesChangeNothing() async throws {
        let f = try await fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let page = try #require(f.model.selectedPage)
        await #expect(throws: StoreError.pageNotFound) {
            try await f.model.editText(on: page, text: "  ", lineBoxes: [.exact(x: 0.1, y: 0.1, width: 0.2, height: 0.02)],
                                       undoManager: nil)
        }
        await #expect(throws: StoreError.pageNotFound) {
            try await f.model.editText(on: page, text: "Words", lineBoxes: [], undoManager: nil)
        }
        #expect(try await f.store.objects(on: page.id).isEmpty)
    }

    private func settled(_ model: DocumentModel) async throws {
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
    }
}
