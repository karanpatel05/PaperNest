import XCTest
import PaperTackCore
import PaperTackStore

/// Your own stickers in the app: a drawing lassoed and saved as a sticker
/// from the selection's ⋯ menu, kept in the library, then placed on another
/// page from the Stickers panel's My Stickers; the empty shelf says how to
/// fill it; the menu item and the shelf in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class MyStickersUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-mystickers-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A two-page notebook with a red scribble on its first page.
    private func open(language: String = "en") async throws -> (XCUIApplication, LibraryStore, [PageID]) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-mystickers-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Sketches", pages: (0..<2).map { _ in
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))
        }, assets: [])
        let pages = try await store.pages(of: item.id).map(\.id)
        let scribble = InkStroke(tool: .pen, color: RGBAColor(red: 0.9, green: 0.1, blue: 0.1), width: 6,
                                 points: [InkPoint(x: 150, y: 200), InkPoint(x: 260, y: 260), InkPoint(x: 380, y: 210)])
        try await store.saveObject(PageObject(pageID: pages[0], zKey: "a", payload: .ink(scribble), modifiedAt: Date()))
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Sketches",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["studio-tool-select"].waitForExistence(timeout: 30), "the notebook did not open")
        return (app, store, pages)
    }

    /// A tool on the toolbar, scrolled into reach on a phone's narrow bar.
    private func tool(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons[identifier]
        let bar = app.scrollViews["notebook-tool-bar"]
        let reach = bar.frame.intersection(app.windows.firstMatch.frame).insetBy(dx: 10, dy: 0)
        for _ in 0..<8 where button.frame.midX > reach.maxX { bar.swipeLeft() }
        for _ in 0..<8 where button.frame.midX < reach.minX { bar.swipeRight() }
        return button
    }

    /// Whether "Saved to My Stickers" was seen. It shows for 2.5 s. XCTest's
    /// wait for the app to settle after the tap took most of that, and
    /// `waitForExistence` first looks a second after it starts, so the notice
    /// had gone by then (iPad, TEST_MATRIX, QA, 2026-12-04). This looks at once,
    /// then every tenth of a second.
    private func sawTheSavedNotice(_ app: XCUIApplication) -> Bool {
        let notice = app.descendants(matching: .any)["selection-sticker-saved"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if notice.exists { return true }
            usleep(100_000)
        }
        return false
    }

    /// Lasso → Select All, and the selection's ⋯ menu opened.
    private func selectEverythingAndOpenItsMenu(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let lasso = tool("studio-tool-lasso", in: app)
        lasso.tap()
        let selectAll = app.buttons["studio-lasso-select-all"]
        // The first tap picks the lasso up, the second opens its settings.
        if !selectAll.waitForExistence(timeout: 3) { lasso.tap() }
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5), "the Lasso's settings did not open", file: file, line: line)
        let panel = app.scrollViews.containing(NSPredicate(format: "identifier == %@", "studio-lasso-select-all")).firstMatch
        for _ in 0..<6 where !selectAll.isHittable && panel.exists { panel.swipeUp(velocity: .slow) }
        selectAll.tap()
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "no selection bar", file: file, line: line)
        more.tap()
    }

    func testADrawingIsSavedAsAStickerAndPlacedOnAnotherPage() async throws {
        let (app, store, pages) = try await open()
        defer { app.terminate() }
        selectEverythingAndOpenItsMenu(app)
        let save = app.buttons["selection-save-sticker"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "no Save as Sticker in the selection's menu")
        XCTAssertEqual(save.label, "Save as Sticker")
        save.tap()
        XCTAssertTrue(sawTheSavedNotice(app), "no word that the sticker was saved")
        snap(app, "saved")
        var kept = try await store.savedPictureStamps()
        for _ in 0..<20 where kept.isEmpty {
            try await Task.sleep(for: .milliseconds(200))
            kept = try await store.savedPictureStamps()
        }
        XCTAssertEqual(kept.count, 1, "the sticker was not kept")
        let onFirst = try await store.objects(on: pages[0])
        XCTAssertEqual(onFirst.count, 1, "saving changed the page")

        // To the second page, and the sticker from My Stickers.
        app.buttons["studio-tool-select"].tap()
        let next = app.buttons["editor-page-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        let counter = app.staticTexts["editor-page-counter"]
        for _ in 0..<30 where counter.label != "Page 2 of 2" { usleep(100_000) }
        XCTAssertEqual(counter.label, "Page 2 of 2")
        tool("studio-tool-sticker", in: app).tap()
        let mine = app.buttons["sticker-mine-0"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "the kept sticker is not in My Stickers")
        XCTAssertEqual(mine.label, "My sticker 1")
        snap(app, "shelf")
        mine.tap()
        var placed = try await store.objects(on: pages[1])
        for _ in 0..<30 where placed.isEmpty {
            try await Task.sleep(for: .milliseconds(200))
            placed = try await store.objects(on: pages[1])
        }
        XCTAssertEqual(placed.count, 1, "nothing placed on the second page")
        guard case .image(let image)? = placed.first?.payload else { return XCTFail("not a placed picture") }
        XCTAssertEqual(image.assetID, kept.first?.assetID, "not the kept sticker")
        snap(app, "placed")
    }

    func testAnEmptyShelfSaysHowToFillIt() async throws {
        let (app, _, _) = try await open()
        defer { app.terminate() }
        tool("studio-tool-sticker", in: app).tap()
        let filter = app.buttons["sticker-filter-mine"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10), "no My Stickers filter")
        filter.tap()
        XCTAssertTrue(app.staticTexts["Lasso something on a page, then choose Save as Sticker in its ⋯ menu."]
                        .waitForExistence(timeout: 5), "the empty shelf does not say how to fill it")
    }

    func testMyStickersInFrenchAndSpanish() async throws {
        for (language, save, shelf) in [("fr", "Enregistrer comme autocollant", "Mes autocollants"),
                                        ("es", "Guardar como pegatina", "Mis pegatinas")] {
            let (app, _, _) = try await open(language: language)
            selectEverythingAndOpenItsMenu(app)
            let item = app.buttons["selection-save-sticker"]
            XCTAssertTrue(item.waitForExistence(timeout: 5), language)
            XCTAssertEqual(item.label, save, language)
            item.tap()
            XCTAssertTrue(sawTheSavedNotice(app), "\(language): no word that the sticker was saved")
            app.buttons["studio-tool-select"].tap()
            tool("studio-tool-sticker", in: app).tap()
            XCTAssertTrue(app.buttons["sticker-mine-0"].waitForExistence(timeout: 10), language)
            XCTAssertTrue(app.buttons["sticker-filter-mine"].label == shelf, "\(language): \(app.buttons["sticker-filter-mine"].label)")
            snap(app, "shelf-\(language)")
            app.terminate()
        }
    }
}
