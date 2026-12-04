import XCTest
import PaperTackCore
import PaperTackStore

/// Read Only (owner, 2026-12-03, the GoodNotes quick wins): from the title
/// menu, the tools give way to a bar that says so; a picture on the page
/// stays where it is, words are copied but not marked, pages still turn;
/// Allow Editing gives the tools back.
@MainActor final class ReadOnlyUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pt-readonly-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Three pages whose first lines are "First page", "Second page" and
    /// "Third page" (18-point Helvetica from x = 72, baseline 140 points down
    /// a 612 × 792 page), and a picture on the first page.
    private func openReport(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let (directory, store, _, first) = try await makeReport()
        return (launch(directory, language: language), store, first)
    }

    /// The library `openReport` opens: its folder, the store, the document
    /// and its first page.
    private func makeReport() async throws -> (URL, LibraryStore, ItemID, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-readonly-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["First page", "Second page", "Third page"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Report.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: (0..<3).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let pages = try await store.pages(of: item.id)
        let first = try XCTUnwrap(pages.first)
        let staged = try store.assets.store(SyntheticDocuments.image(width: 100, height: 100, type: .png), kind: .png,
                                            originalFilename: nil)
        _ = try await store.placeImage(staged, on: first.id, frame: CGRect(x: 360, y: 300, width: 140, height: 140))
        return (directory, store, item.id, first.id)
    }

    /// The app, opened on the report in `directory`.
    private func launch(_ directory: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Report", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 15))
        return app
    }

    private func waitForPage(_ app: XCUIApplication, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !(page.exists && page.label == label) { usleep(100_000) }
        XCTAssertEqual(page.exists ? page.label : "<absent>", label, file: file, line: line)
    }

    private func menuItem(_ app: XCUIApplication, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Report")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "no title to open the menu from", file: file, line: line)
        title.tap()
        let item = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(label) is not in the title menu", file: file, line: line)
        item.tap()
    }

    /// A point on the page, given in the PDF's own points from its top-left.
    private func point(_ x: Double, _ y: Double, on page: XCUIElement) -> XCUICoordinate {
        page.coordinate(withNormalizedOffset: CGVector(dx: x / 612, dy: y / 792))
    }

    private static func pictureFrame(_ objects: [PageObject]) -> CGRect? {
        for object in objects { if case .image(let picture) = object.payload { return picture.frame } }
        return nil
    }

    /// Drags the picture 120 points straight down, so it is never a flick
    /// that turns the page.
    private func dragPicture(_ app: XCUIApplication, on page: XCUIElement) {
        let start = point(430, 370, on: page)
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 120)), withVelocity: .default,
                    thenHoldForDuration: 0.1)
        usleep(1_200_000)
    }

    /// The picture's top edge once the library has settled, waiting up to
    /// `timeout` for it to pass `beyond`.
    private func pictureTop(_ store: LibraryStore, _ pageID: PageID, beyond: Double? = nil,
                            timeout: TimeInterval = 5) async throws -> Double {
        let deadline = Date().addingTimeInterval(timeout)
        var objects = try await store.objects(on: pageID)
        var top = try XCTUnwrap(Self.pictureFrame(objects)).minY
        while let beyond, top <= beyond, Date() < deadline {
            try await Task.sleep(for: .milliseconds(200))
            objects = try await store.objects(on: pageID)
            top = try XCTUnwrap(Self.pictureFrame(objects)).minY
        }
        return top
    }

    func testReadOnlyPutsTheToolsAwayAndKeepsThePageAsItIs() async throws {
        let (app, store, pageID) = try await openReport()
        defer { app.terminate() }
        let page = app.images["document-page-image"]
        waitForPage(app, "Page 1 of 3")
        XCTAssertTrue(app.buttons["studio-tool-select"].exists, "no tools to put away")
        XCTAssertTrue(app.descendants(matching: .any)["movable-mark"].firstMatch.waitForExistence(timeout: 10),
                      "the picture is not on the page")
        let before = try await pictureTop(store, pageID)

        menuItem(app, "Read Only")
        let bar = app.descendants(matching: .any)["editor-read-only-bar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "no sign that the document is read only")
        XCTAssertFalse(app.buttons["studio-tool-select"].exists, "the tools stayed")
        XCTAssertFalse(app.buttons["studio-drawing-toggle"].exists, "the drawing switch stayed")
        XCTAssertFalse(app.buttons["notebook-undo"].exists, "Undo stayed")
        XCTAssertFalse(app.buttons["editor-panels"].isEnabled, "Document Tools can still be opened")
        XCTAssertFalse(app.descendants(matching: .any)["movable-mark"].firstMatch.exists, "the picture can still be picked up")
        snap(app, "read-only")

        // The picture stays where it is.
        dragPicture(app, on: page)
        let still = try await pictureTop(store, pageID)
        XCTAssertEqual(still, before, accuracy: 0.5, "the picture moved")
        waitForPage(app, "Page 1 of 3")

        // Words are copied, not marked.
        let selection = app.descendants(matching: .any).matching(identifier: "text-selection").firstMatch
        XCTAssertTrue(selection.waitForExistence(timeout: 10), "the words cannot be selected")
        point(100, 134, on: page).press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["text-selection-copy"].waitForExistence(timeout: 5), "nothing to copy the words with")
        XCTAssertFalse(app.buttons["text-selection-highlight"].exists, "the words can still be highlighted")
        snap(app, "read-only-words")
        point(300, 700, on: page).tap()

        // Pages still turn.
        page.swipeLeft()
        waitForPage(app, "Page 2 of 3")
        page.swipeRight()
        waitForPage(app, "Page 1 of 3")

        // Allow Editing: the tools are back and the picture moves again.
        app.buttons["editor-allow-editing"].tap()
        XCTAssertTrue(app.buttons["studio-tool-select"].waitForExistence(timeout: 5), "the tools did not come back")
        XCTAssertFalse(bar.exists)
        XCTAssertTrue(app.buttons["editor-panels"].isEnabled, "Document Tools did not come back")
        XCTAssertTrue(app.descendants(matching: .any)["movable-mark"].firstMatch.waitForExistence(timeout: 10))
        dragPicture(app, on: page)
        let moved = try await pictureTop(store, pageID, beyond: before + 20)
        XCTAssertGreaterThan(moved, before + 20, "the picture did not move once editing was allowed")
    }

    func testTheSwitchAndTheBarInFrenchAndSpanish() async throws {
        for (language, menu, allow) in [("fr", "Lecture seule", "Permettre l’édition"),
                                        ("es", "Solo lectura", "Permitir edición")] {
            let (app, _, _) = try await openReport(language: language)
            menuItem(app, menu)
            let button = app.buttons["editor-allow-editing"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertEqual(button.label, allow)
            snap(app, "\(language)-read-only")
            app.terminate()
        }
    }

    /// Waits up to five seconds for the library to say whether the document
    /// is read only: the app writes it before the window changes.
    private func waitForStored(_ store: LibraryStore, _ item: ItemID, readOnly: Bool,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        var stored = try await store.isReadOnly(item)
        while stored != readOnly, Date() < deadline {
            try await Task.sleep(for: .milliseconds(200))
            stored = try await store.isReadOnly(item)
        }
        XCTAssertEqual(stored, readOnly, "the library does not hold what was chosen", file: file, line: line)
    }

    /// Left read only, the document opens read only again after the app is
    /// quit; once editing is allowed, it opens for editing again.
    func testADocumentLeftReadOnlyOpensReadOnlyAgain() async throws {
        let (directory, store, itemID, _) = try await makeReport()
        var app = launch(directory)
        waitForPage(app, "Page 1 of 3")
        XCTAssertTrue(app.buttons["studio-tool-select"].exists, "it did not open for editing")
        menuItem(app, "Read Only")
        XCTAssertTrue(app.descendants(matching: .any)["editor-read-only-bar"].firstMatch.waitForExistence(timeout: 5))
        try await waitForStored(store, itemID, readOnly: true)
        app.terminate()

        app = launch(directory)
        let bar = app.descendants(matching: .any)["editor-read-only-bar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "it opened for editing")
        XCTAssertFalse(app.buttons["studio-tool-select"].exists, "the tools are out")
        XCTAssertFalse(app.buttons["editor-panels"].isEnabled, "Document Tools can be opened")
        XCTAssertFalse(app.descendants(matching: .any)["movable-mark"].firstMatch.exists, "the picture can be picked up")
        snap(app, "reopened-read-only")
        app.buttons["editor-allow-editing"].tap()
        XCTAssertTrue(app.buttons["studio-tool-select"].waitForExistence(timeout: 5), "the tools did not come back")
        try await waitForStored(store, itemID, readOnly: false)
        app.terminate()

        app = launch(directory)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["studio-tool-select"].waitForExistence(timeout: 10), "it opened read only again")
        XCTAssertFalse(app.descendants(matching: .any)["editor-read-only-bar"].firstMatch.exists)
        snap(app, "reopened-editable")
    }
}
