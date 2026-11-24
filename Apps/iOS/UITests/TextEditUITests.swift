import XCTest
import PaperNestCore
import PaperNestStore

/// Edit Text on a PDF's own words: press a word, tap Edit Text, retype it in
/// the editor that opens in its place, and Undo brings the old word back.
/// What the exported file holds is proved by `TextEditExportTests`.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class TextEditUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-text-edit-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// One page of a digital PDF whose first line is "Total due 40", in
    /// 18-point Helvetica from x = 72 with its baseline 140 points down a
    /// 612 × 792 page.
    private func openBill(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papernest-text-edit-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["Total due 40\nKeep this line"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Bill.pdf")
        let item = try await store.createItem(kind: .document, name: "Bill", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let pageID = try await store.pages(of: item.id)[0].id
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Bill",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store, pageID)
    }

    private func waitFor(_ what: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line,
                         _ condition: () async throws -> Bool) async rethrows {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await condition() { break }
            try? await Task.sleep(for: .milliseconds(150))
        }
        let met = try await condition()
        XCTAssertTrue(met, what, file: file, line: line)
    }

    /// Presses and holds on the "40" of "Total due 40".
    private func selectFigure(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async {
        let page = app.images["document-page-image"]
        XCTAssertTrue(page.waitForExistence(timeout: 10), file: file, line: line)
        let selection = app.descendants(matching: .any).matching(identifier: "text-selection").firstMatch
        XCTAssertTrue(selection.waitForExistence(timeout: 10), "the page's words were not read", file: file, line: line)
        page.coordinate(withNormalizedOffset: CGVector(dx: 160.0 / 612, dy: 134.0 / 792)).press(forDuration: 0.9)
        await waitFor("pressing the figure did not select it", file: file, line: line) {
            (selection.value as? String) == "40"
        }
    }

    private func edits(_ store: LibraryStore, _ page: PageID) async throws -> [TextBox] {
        try await store.objects(on: page).compactMap { object in
            if case .text(let box) = object.payload, box.covers != nil { return box }
            return nil
        }
    }

    func testEditTextReplacesAWordAndUndoBringsItBack() async throws {
        let (app, store, page) = try await openBill()
        defer { app.terminate() }
        await selectFigure(in: app)
        let edit = app.buttons["text-selection-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "no Edit Text in the selection bar")
        XCTAssertEqual(edit.label, "Edit Text")
        snap(app, "selected")
        edit.tap()

        let editor = app.textViews["inline-text-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "the words did not open to be retyped")
        XCTAssertEqual(editor.value as? String, "40")
        try await waitFor("the edit was not saved with its patch") { try await edits(store, page).count == 1 }
        // The opened words start selected: typing replaces them.
        editor.typeText("45")
        XCTAssertEqual(editor.value as? String, "45", "the editor holds the wrong words")
        snap(app, "retyping")
        app.buttons["inline-text-done"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        try await waitFor("the new words were not saved") { try await edits(store, page).first?.text == "45" }
        let after = try await edits(store, page).map(\.text)
        XCTAssertEqual(after, ["45"], "saved: \(after)")
        let saved = try await edits(store, page)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.covers?.count, 1, "retyping lost the patch over the old words")
        // The old word is no longer the page's: the text selection cannot pick it.
        snap(app, "edited")

        let undo = app.buttons["notebook-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        try await waitFor("Undo did not take back the retyping") { try await edits(store, page).first?.text == "40" }
        undo.tap()
        try await waitFor("Undo did not take the edit away") { try await edits(store, page).isEmpty }
    }

    func testEditTextInFrenchAndSpanish() async throws {
        for (language, label) in [("fr", "Modifier le texte"), ("es", "Editar texto")] {
            let (app, _, _) = try await openBill(language: language)
            await selectFigure(in: app)
            let edit = app.buttons["text-selection-edit"]
            XCTAssertTrue(edit.waitForExistence(timeout: 5), "\(language): no Edit Text")
            XCTAssertEqual(edit.label, label, "\(language)")
            XCTAssertLessThanOrEqual(edit.frame.maxX, app.frame.maxX, "\(language): the bar runs off the screen")
            snap(app, "bar-\(language)")
            app.terminate()
        }
    }
}
