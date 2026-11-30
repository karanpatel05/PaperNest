import XCTest
import PaperNestCore
import PaperNestStore

/// Closing the editor's only tab leaves the editor (`CloseDocumentAction`).
/// On iPhone the document is pushed over Home, on iPad onto the library's
/// path, so running on both covers both ways out.
@MainActor final class EditorCloseUITests: XCTestCase {
    func testClosingTheOnlyTabLeavesTheEditor() async throws {
        continueAfterFailure = false
        let directory = URL(fileURLWithPath: "/tmp/papernest-editorclose-\(UUID().uuidString)")
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Only tab", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))
        ], assets: [])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Only tab", "-AppleLanguages", "(en)"]
        app.launch()
        defer { app.terminate() }
        let back = app.buttons["editor-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 30), "the document should open")

        let menu = app.buttons["document-tabs-menu"]
        if menu.exists {
            menu.tap()
            let close = app.buttons["Close document tab"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            close.tap()
        } else {
            let close = app.buttons["document-tab-close-\(item.id.rawValue)"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            close.tap()
        }
        XCTAssertTrue(back.waitForNonExistence(timeout: 20), "closing the only tab should leave the editor")
    }
}
