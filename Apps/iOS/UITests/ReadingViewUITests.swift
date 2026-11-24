import XCTest
import PaperNestCore
import PaperNestStore

/// The reading view: the title menu's Reading View shows the document's words
/// reflowed, opening at the page being read; the text size goes up and down;
/// a page's number turns to that page and closes the view; Done closes it.
/// Each test makes its own library. Screenshots: `/tmp/pn-readingview-shots`.
@MainActor final class ReadingViewUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-readingview-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A three-page digital PDF, opened.
    private func openReport(language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papernest-readingview-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["Quarterly budget review", "Nothing much on this one", "Final budget figures"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Report.pdf")
        _ = try await store.createItem(kind: .document, name: "Report", pages: (0..<3).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Report", "-AppleLanguages", "(\(language))"]
        app.launch()
        // `-PaperNestDebugOpenItem` is skipped when it runs before the library
        // is ready (`RootView.openDebugItemIfRequested`), which happened on
        // iPhone on 2026-11-23: the document is then opened from Recent, as a
        // person would.
        if !app.buttons["editor-find"].waitForExistence(timeout: 15) {
            let recent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Report,")).firstMatch
            if recent.waitForExistence(timeout: 5) { recent.tap() }
        }
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 15))
        return app
    }

    private func waitForPage(_ app: XCUIApplication, _ label: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !(page.exists && page.label == label) { usleep(100_000) }
        XCTAssertEqual(page.exists ? page.label : "<absent>", label, file: file, line: line)
    }

    private func chooseFromTitleMenu(_ app: XCUIApplication, _ name: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Report")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "no title to open the menu from", file: file, line: line)
        title.tap()
        let item = app.buttons[name].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(name) is not in the title menu", file: file, line: line)
        item.tap()
    }

    private func goToPage(_ app: XCUIApplication, _ number: Int) {
        chooseFromTitleMenu(app, "Go to Page…")
        let alert = app.alerts["Go to Page…"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.textFields.firstMatch.typeText("\(number)")
        alert.buttons["Go"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        waitForPage(app, "Page \(number) of 3")
    }

    func testReadingViewOpensAtThePageAndTurnsBackToAnother() async throws {
        let app = try await openReport()
        defer { app.terminate() }
        goToPage(app, 3)

        chooseFromTitleMenu(app, "Reading View")
        let view = app.descendants(matching: .any)["reading-view"].firstMatch
        XCTAssertTrue(view.waitForExistence(timeout: 10), "the reading view did not open")
        // Opened at the page being read, with its words reflowed.
        let third = app.buttons["reading-view-page-3"]
        XCTAssertTrue(third.waitForExistence(timeout: 10))
        let words = app.staticTexts["Final budget figures"]
        XCTAssertTrue(words.waitForExistence(timeout: 10), "page 3's words are not shown")
        XCTAssertTrue(third.isHittable, "the view did not open at page 3")
        XCTAssertTrue(app.staticTexts["Quarterly budget review"].waitForExistence(timeout: 10), "page 1's words are not shown")
        snap(app, "page-3")

        // Larger and smaller text.
        let larger = app.buttons["reading-view-larger"], smaller = app.buttons["reading-view-smaller"]
        XCTAssertEqual(larger.value as? String, "17")
        larger.tap()
        XCTAssertEqual(larger.value as? String, "19")
        larger.tap()
        XCTAssertEqual(smaller.value as? String, "22")
        snap(app, "larger")
        smaller.tap(); smaller.tap()
        XCTAssertEqual(smaller.value as? String, "17")

        // Page 1's number turns the document to page 1 and closes the view.
        let first = app.buttons["reading-view-page-1"]
        for _ in 0..<6 where !first.isHittable { view.swipeDown() }
        XCTAssertTrue(first.isHittable, "page 1's number cannot be reached")
        first.tap()
        XCTAssertTrue(view.waitForNonExistence(timeout: 10), "the reading view stayed open")
        waitForPage(app, "Page 1 of 3")

        // Done closes it where the reader was.
        chooseFromTitleMenu(app, "Reading View")
        XCTAssertTrue(view.waitForExistence(timeout: 10))
        app.buttons["reading-view-done"].tap()
        XCTAssertTrue(view.waitForNonExistence(timeout: 10))
        waitForPage(app, "Page 1 of 3")
    }

    /// French and Spanish: the menu item and the page numbers are translated
    /// and the words still show.
    func testReadingViewInFrenchAndSpanish() async throws {
        for (language, item, marker) in [("fr", "Mode lecture", "Page 1"), ("es", "Vista de lectura", "Página 1")] {
            let app = try await openReport(language: language)
            // Title-menu items are found by their words; the menu does not carry identifiers.
            chooseFromTitleMenu(app, item)
            let view = app.descendants(matching: .any)["reading-view"].firstMatch
            XCTAssertTrue(view.waitForExistence(timeout: 10), "\(language): the reading view did not open")
            XCTAssertTrue(app.buttons["reading-view-page-1"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["reading-view-page-1"].label.hasPrefix(marker), "\(language): \(app.buttons["reading-view-page-1"].label)")
            XCTAssertTrue(app.staticTexts["Quarterly budget review"].waitForExistence(timeout: 10))
            snap(app, "open-\(language)")
            app.buttons["reading-view-done"].tap()
            XCTAssertTrue(view.waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }
}
