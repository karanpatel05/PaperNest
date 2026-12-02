import XCTest
import PaperTackCore
import PaperTackStore

/// Find's options in the app: Whole Words, then Match Case, each narrowing
/// the count as soon as it is chosen, the menu saying which are on, and the
/// options in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class FindOptionsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-find-options-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func open(language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papertack-find-options-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Budget budget budgets"]), kind: .pdf,
                                           originalFilename: "Budget.pdf")
        _ = try await store.createItem(kind: .document, name: "Budget", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Budget",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return app
    }

    private func search(_ app: XCUIApplication, _ text: String) {
        app.buttons["editor-find"].tap()
        let field = app.textFields["find-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no find field")
        field.typeText(text)
    }

    private func statusSays(_ app: XCUIApplication, _ expected: String) -> Bool {
        let status = app.descendants(matching: .any).matching(identifier: "find-status").firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !(status.exists && status.label == expected) { usleep(100_000) }
        return status.exists && status.label == expected
    }

    /// Opens the options menu and chooses `option`.
    private func choose(_ option: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["find-options"].tap()
        let item = app.buttons[option]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no \(option) in the options", file: file, line: line)
        item.tap()
    }

    func testWholeWordsThenMatchCaseNarrowTheCount() async throws {
        let app = try await open()
        defer { app.terminate() }
        search(app, "budget")
        XCTAssertTrue(statusSays(app, "1 of 3"), "Budget, budget and budgets")
        XCTAssertEqual(app.buttons["find-options"].value as? String, "None")

        choose("Whole Words", in: app)
        XCTAssertTrue(statusSays(app, "1 of 2"), "budgets is left out")
        choose("Match Case", in: app)
        XCTAssertTrue(statusSays(app, "1 of 1"), "only the small-letter budget")
        XCTAssertEqual(app.buttons["find-options"].value as? String, "Match Case, Whole Words")
        snap(app, "both")

        choose("Match Case", in: app)
        XCTAssertTrue(statusSays(app, "1 of 2"), "Match Case off again")
    }

    func testTheOptionsInFrenchAndSpanish() async throws {
        for (language, matchCase, wholeWords) in [("fr", "Respecter la casse", "Mots entiers"),
                                                  ("es", "Coincidir mayúsculas", "Palabras completas")] {
            let app = try await open(language: language)
            search(app, "budget")
            app.buttons["find-options"].tap()
            XCTAssertTrue(app.buttons[matchCase].waitForExistence(timeout: 5), "\(language): no \(matchCase)")
            XCTAssertTrue(app.buttons[wholeWords].exists, "\(language): no \(wholeWords)")
            snap(app, "menu-\(language)")
            app.buttons[wholeWords].tap()
            XCTAssertTrue(statusSays(app, language == "fr" ? "1 sur 2" : "1 de 2"), "\(language): Whole Words did not narrow")
            app.terminate()
        }
    }
}
