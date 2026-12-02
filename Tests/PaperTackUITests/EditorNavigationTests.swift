import Foundation
import SwiftUI
import Testing
import PaperTackCore
@testable import PaperTackUI

/// Back, and closing the last tab, go through the action `RootView` hands the
/// editor (`CloseDocumentAction`), not through SwiftUI's `dismiss`.
@MainActor @Suite struct EditorNavigationTests {
    private func library() -> (LibraryModel, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (LibraryModel(session: LibrarySession(libraryURL: root), startsAtHome: true), root)
    }

    /// The stored properties of `view` that read `dismiss`.
    private func dismissReaders(in view: Any) -> [String] {
        Mirror(reflecting: view).children.compactMap { child in
            type(of: child.value) == Environment<DismissAction>.self ? child.label ?? "?" : nil
        }
    }

    /// When the editor read `dismiss`, the pushed editor's `dismiss` changed
    /// dozens of times a second for seconds at a time, every change re-ran
    /// the editor's whole body, and opening a document on an iPhone took 3 to
    /// 20 seconds at full CPU (2026-11-30).
    @Test func theEditorDoesNotReadDismiss() {
        let (model, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = ItemID.make()
        let close = CloseDocumentAction(model: model, presentation: .overHome)
        let workspace = DocumentWorkspace(initialID: id, session: model.session, tabs: DocumentTabs(), closeEditor: close)
        let editor = DocumentView(itemID: id, session: model.session, closeEditor: close)
        #expect(dismissReaders(in: workspace).isEmpty)
        #expect(dismissReaders(in: editor).isEmpty)
    }

    @Test func closingADocumentPushedOverHomeReturnsToHome() {
        let (model, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        model.homeDocument = ItemID.make()
        CloseDocumentAction(model: model, presentation: .overHome)()
        #expect(model.homeDocument == nil)
    }

    @Test func closingADocumentOnThePathPopsOnlyIt() {
        let (model, root) = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = ItemID.make(), second = ItemID.make()
        model.path = [first, second]
        let close = CloseDocumentAction(model: model, presentation: .onPath)
        close()
        #expect(model.path == [first])
        close()
        close() // Nothing left to pop: no change, no trap.
        #expect(model.path.isEmpty)
    }
}
