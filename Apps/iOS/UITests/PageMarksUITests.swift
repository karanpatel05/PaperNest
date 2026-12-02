import XCTest
import PaperTackCore
import PaperTackStore

/// The export sheet's page numbers, header and footer. What the written file
/// holds is proved by `PageMarksTests`; this proves the choices are offered
/// for a PDF, respond, and read in each language.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class PageMarksUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-page-marks-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func openExport(language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papertack-page-marks-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        _ = try await store.createItem(kind: .notebook, name: "Notes", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Notes", "-PaperTackDebugShowExport", "YES",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        let pdf = app.buttons["export-format-pdf"]
        XCTAssertTrue(pdf.waitForExistence(timeout: 30), "the export sheet did not open")
        pdf.tap()
        return app
    }

    /// Scrolls the export form until `element` can be tapped above the bar.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let form = app.collectionViews.containing(.button, identifier: "export-format-pdf").firstMatch
        let frame = form.exists ? form.frame : app.frame
        let bar = app.buttons["export-destination-save"]
        func inSight() -> Bool {
            element.exists && element.isHittable && (!bar.exists || element.frame.maxY < bar.frame.minY - 8)
        }
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        for _ in 0..<12 where !inSight() {
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    func testChoosingPageNumbersAndAHeader() async throws {
        let app = try await openExport()
        defer { app.terminate() }
        let none = app.buttons["export-page-numbers-none"]
        reveal(none, in: app)
        XCTAssertTrue(none.exists, "no page numbers choice for a PDF")
        XCTAssertFalse(app.buttons["export-number-position-bottomRight"].exists, "positions shown with no numbers")
        let ofTotal = app.buttons["export-page-numbers-ofTotal"]
        ofTotal.tap()
        let right = app.buttons["export-number-position-bottomRight"]
        reveal(right, in: app)
        XCTAssertTrue(right.exists, "no positions once numbers are chosen")
        right.tap()
        XCTAssertNotEqual(value(right), value(app.buttons["export-number-position-bottomCenter"]), "the position did not change")
        let header = app.textFields["export-page-header"]
        reveal(header, in: app)
        header.tap()
        header.typeText("Draft copy")
        // Each keystroke starts the size estimate again, and the field's value
        // can be read a moment behind what was typed: wait for it.
        let typed = expectation(for: NSPredicate(format: "value == %@", "Draft copy"), evaluatedWith: header)
        await fulfillment(of: [typed], timeout: 10)
        snap(app, "chosen")
        // Bates asks for its prefix.
        let bates = app.buttons["export-page-numbers-bates"]
        reveal(bates, in: app)
        bates.tap()
        let prefix = app.textFields["export-bates-prefix"]
        reveal(prefix, in: app)
        XCTAssertTrue(prefix.exists, "no Bates prefix")
    }

    func testPageNumbersReadInFrenchAndSpanish() async throws {
        for (language, footer) in [("fr", "Pied de page"), ("es", "Pie de página")] {
            let app = try await openExport(language: language)
            let field = app.textFields["export-page-footer"]
            reveal(field, in: app)
            XCTAssertTrue(field.exists, "\(language): no footer field")
            XCTAssertEqual(field.label, footer, language)
            let ofTotal = app.buttons["export-page-numbers-ofTotal"]
            reveal(ofTotal, in: app)
            XCTAssertLessThanOrEqual(ofTotal.frame.maxX, app.frame.maxX, "\(language): off the screen")
            snap(app, "section-\(language)")
            app.terminate()
        }
    }
}
