import XCTest
import PaperTackCore
import PaperTackStore

/// Find & Redact from Document Tools: a word found on two pages of three, the
/// warning that the third still shows the same original, email addresses
/// added to find all three, a page previewed as it will be written, and all
/// three redacted after one more question — the library holding the
/// redacted pictures afterwards. And the sheet in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class FindRedactUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-findredact-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A three-page statement, all from one PDF.
    private func seed() async throws -> (URL, LibraryStore, ItemID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-findredact-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["BUDGET 2026 SECRET", "Contact jane@example.com", "Final BUDGET figures"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Statement.pdf")
        let item = try await store.createItem(kind: .document, name: "Statement", pages: (0..<3).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        return (directory, store, item.id)
    }

    private func launch(_ directory: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Statement", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func openFindRedact(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "no document", file: file, line: line)
        let tool = app.buttons["utilities-find-redact"]
        app.revealInDocumentTools(tool)
        XCTAssertTrue(tool.exists, "no Find & Redact in Document Tools", file: file, line: line)
        tool.tap()
        XCTAssertTrue(app.textFields["find-redact-query"].waitForExistence(timeout: 10), "the sheet did not open", file: file, line: line)
    }

    /// An element of the sheet's form, scrolled to: a Form's rows exist only on screen.
    private func reach(_ element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        return element
    }

    private func turnOn(_ toggle: XCUIElement) {
        if (toggle.value as? String) != "1" { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
    }

    private func waitForLabel(_ element: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !(element.exists && element.label.contains(text)) { usleep(200_000) }
        XCTAssertTrue(element.exists && element.label.contains(text), "\(element.exists ? element.label : "<absent>") lacks \(text)",
                      file: file, line: line)
    }

    func testFindPreviewAndRedactAcrossPages() async throws {
        let (directory, store, itemID) = try await seed()
        let app = launch(directory)
        defer { app.terminate() }
        openFindRedact(app)

        let query = app.textFields["find-redact-query"]
        query.tap()
        // Return searches, and puts the keyboard away.
        query.typeText("budget\n")
        let summary = app.descendants(matching: .any)["find-redact-summary"].firstMatch
        waitForLabel(summary, "Matches: 2 · Pages: 2")
        XCTAssertTrue(reach(app.switches["find-redact-page-1"], in: app).exists)
        XCTAssertTrue(reach(app.switches["find-redact-page-3"], in: app).exists)
        XCTAssertTrue(reach(app.descendants(matching: .any)["find-redact-shared-warning"].firstMatch, in: app).exists,
                      "no warning that page 2 still shows the same original")
        snap(app, "budget")

        // Email addresses too: page 2's address makes it three of three.
        app.swipeDown()
        app.swipeDown()
        turnOn(reach(app.switches["find-redact-pattern-emailAddresses"], in: app))
        reach(app.buttons["find-redact-search"], in: app).tap()
        waitForLabel(summary, "Matches: 3 · Pages: 3")
        XCTAssertFalse(app.descendants(matching: .any)["find-redact-shared-warning"].firstMatch.exists,
                       "every page of the PDF is chosen: nothing of it stays")

        // Page 1 as it will be written.
        reach(app.buttons["find-redact-preview-1"], in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["find-redact-preview-image"].firstMatch.waitForExistence(timeout: 20),
                      "no preview of the redacted page")
        snap(app, "preview")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let before = try await store.pages(of: itemID)
        reach(app.buttons["find-redact-apply"], in: app).tap()
        let confirm = app.buttons["Redact"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Redact was not asked about")
        snap(app, "confirm")
        confirm.tap()
        XCTAssertTrue(app.descendants(matching: .any)["find-redact-finished"].firstMatch.waitForExistence(timeout: 60),
                      "the pages were not redacted")
        snap(app, "finished")
        let after = try await store.pages(of: itemID)
        XCTAssertEqual(after.map(\.id), before.map(\.id), "the pages keep their places")
        for (index, page) in after.enumerated() {
            if case .image = page.content {} else { XCTFail("page \(index + 1) is not the redacted picture") }
        }
        app.buttons["find-redact-done"].tap()
    }

    func testTheSheetInFrenchAndSpanish() async throws {
        for (language, title, find) in [("fr", "Rechercher et caviarder", "Rechercher"),
                                        ("es", "Buscar y censurar", "Buscar")] {
            let (directory, _, _) = try await seed()
            let app = launch(directory, language: language)
            openFindRedact(app)
            XCTAssertTrue(app.navigationBars[title].exists, "\(language): no \(title)")
            let search = reach(app.buttons["find-redact-search"], in: app)
            XCTAssertEqual(search.label, find, language)
            let emails = reach(app.switches["find-redact-pattern-emailAddresses"], in: app)
            XCTAssertLessThanOrEqual(emails.frame.maxX, app.frame.maxX, "\(language): a row runs off the screen")
            snap(app, "sheet-\(language)")
            app.terminate()
        }
    }
}
