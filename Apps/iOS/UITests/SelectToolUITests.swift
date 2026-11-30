import XCTest
import PaperNestCore
import PaperNestStore

/// The notes toolbar's Select tool (owner, 2026-11-29): first in the row,
/// before the pen, and in hand when a notebook opens, so a finger moves
/// through the pages and on to the button that adds one, saving nothing on
/// the way. A drawing tool takes over from it and it takes back over; its
/// name in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class SelectToolUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-select-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func open(pages: Int = 1, language: String = "en") async throws -> (XCUIApplication, LibraryStore, ItemID) {
        let directory = URL(fileURLWithPath: "/tmp/papernest-select-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Sketches", pages: (0..<pages).map { _ in
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined))
        }, assets: [])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Sketches",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["studio-tool-select"].waitForExistence(timeout: 30), "the notebook did not open")
        return (app, store, item.id)
    }

    /// Everything saved on the notebook's pages, ink and moves alike.
    private func savedMarks(_ store: LibraryStore, _ item: ItemID) async throws -> Int {
        var count = 0
        for page in try await store.pages(of: item) { count += try await store.objects(on: page.id).count }
        return count
    }

    private func drag(across app: XCUIApplication) {
        let page = app.images["document-page-image"]
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
            .press(forDuration: 0.1, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.55)))
    }

    func testANotebookOpensWithSelectFirstAndInHand() async throws {
        let (app, _, _) = try await open()
        defer { app.terminate() }
        let select = app.buttons["studio-tool-select"], pen = app.buttons["studio-tool-pen"]
        let lasso = app.buttons["studio-tool-lasso"]
        XCTAssertEqual(select.label, "Select")
        XCTAssertEqual(select.value as? String, "Selected", "Select is not in hand when the notebook opens")
        XCTAssertEqual(pen.value as? String, "Not selected")
        XCTAssertEqual(lasso.value as? String, "Not selected", "the lasso is no longer what a notebook opens with")
        XCTAssertLessThan(select.frame.maxX, pen.frame.minX + 1, "Select is not before the pen")
        XCTAssertTrue(select.isHittable && pen.isHittable, "Select and the pen are not both in reach on opening")
        snap(app, "opened")
    }

    /// With Select in hand a finger goes down through the pages to the button
    /// that adds one, and nothing is drawn or moved on the way.
    func testWithSelectAFingerMovesThroughThePagesAndAddsOne() async throws {
        let (app, store, item) = try await open(pages: 3)
        defer { app.terminate() }
        let counter = app.staticTexts["editor-page-counter"]
        XCTAssertTrue(counter.waitForExistence(timeout: 10))
        XCTAssertEqual(counter.label, "Page 1 of 3")
        let page = app.images["document-page-image"]
        for _ in 0..<6 where counter.label == "Page 1 of 3" { page.swipeUp() }
        XCTAssertNotEqual(counter.label, "Page 1 of 3", "a finger did not move on from the first page")
        let add = app.buttons["notebook-scroll-add"]
        for _ in 0..<12 where !(add.exists && add.isHittable) {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
        }
        // Reaching the end may add the page by itself; otherwise the button does.
        var count = try await store.pages(of: item).count
        if count == 3 {
            XCTAssertTrue(add.exists && add.isHittable, "the button that adds a page was not reached")
            add.tap()
            for _ in 0..<30 where count == 3 {
                try await Task.sleep(for: .milliseconds(200))
                count = try await store.pages(of: item).count
            }
        }
        XCTAssertEqual(count, 4, "no page was added")
        let saved = try await savedMarks(store, item)
        XCTAssertEqual(saved, 0, "moving through the pages drew or moved something")
        XCTAssertEqual(app.buttons["studio-tool-select"].value as? String, "Selected")
        snap(app, "added")
    }

    /// A drawing tool takes over from Select, and Select takes back over. On
    /// a phone, where a picked-up pen draws with a finger, the same drag
    /// draws with the pen and saves nothing with Select.
    func testADrawingToolTakesOverAndSelectTakesBack() async throws {
        let (app, store, item) = try await open()
        defer { app.terminate() }
        let select = app.buttons["studio-tool-select"], pen = app.buttons["studio-tool-pen"]
        pen.tap()
        XCTAssertEqual(pen.value as? String, "Selected")
        XCTAssertEqual(select.value as? String, "Not selected", "two tools in hand")
        if !isPad {
            drag(across: app)
            var saved = try await savedMarks(store, item)
            for _ in 0..<20 where saved == 0 {
                try await Task.sleep(for: .milliseconds(200))
                saved = try await savedMarks(store, item)
            }
            XCTAssertEqual(saved, 1, "the pen did not draw")
        }
        select.tap()
        XCTAssertEqual(select.value as? String, "Selected")
        XCTAssertEqual(pen.value as? String, "Not selected")
        let before = try await savedMarks(store, item)
        drag(across: app)
        try await Task.sleep(for: .milliseconds(1500))
        let after = try await savedMarks(store, item)
        XCTAssertEqual(after, before, "a drag with Select in hand drew something")
        // Its second tap opens nothing: it has no settings.
        select.tap()
        XCTAssertFalse(app.buttons["studio-settings-done"].waitForExistence(timeout: 2), "Select opened a panel")
        XCTAssertEqual(select.value as? String, "Selected")
    }

    func testTheSelectToolInFrenchAndSpanish() async throws {
        for (language, name) in [("fr", "Sélection"), ("es", "Seleccionar")] {
            let (app, _, _) = try await open(language: language)
            let select = app.buttons["studio-tool-select"]
            XCTAssertEqual(select.label, name, language)
            XCTAssertEqual(select.value as? String, language == "fr" ? "Sélectionné" : "Seleccionado", language)
            snap(app, "opened-\(language)")
            app.terminate()
        }
    }
}
