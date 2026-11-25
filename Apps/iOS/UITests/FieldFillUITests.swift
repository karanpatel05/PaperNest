import XCTest
import PaperNestCore
import PaperNestStore

/// Fill Form on a form printed flat: Find Fields to Fill outlines its
/// blanks, a tap on a line takes typing there, a tap on a box ticks it, and
/// both are read back from the library; the buttons in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class FieldFillUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-field-fill-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func open(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papernest-field-fill-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.flatFormPDF(), kind: .pdf, originalFilename: "Application.pdf")
        let item = try await store.createItem(kind: .document, name: "Application", pages: (0..<2).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let page = try await store.pages(of: item.id)[0].id
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Application",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store, page)
    }

    /// Document Tools → Fill Form, which finds no form here and offers to
    /// find the blanks; returns the offer's label.
    @discardableResult
    private func findFields(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> String {
        let fill = app.buttons["editor-fill-form"]
        app.revealInDocumentTools(fill, file: file, line: line)
        fill.tap()
        let find = app.buttons["form-find-fields"]
        XCTAssertTrue(find.waitForExistence(timeout: 20), "Fill Form did not offer to find fields", file: file, line: line)
        let label = find.label
        find.tap()
        XCTAssertTrue(app.descendants(matching: .any)["field-fill-bar"].waitForExistence(timeout: 10), "no fields bar",
                      file: file, line: line)
        return label
    }

    private func texts(_ store: LibraryStore, _ page: PageID) async throws -> [TextBox] {
        try await store.objects(on: page).compactMap { if case .text(let box) = $0.payload { box } else { nil } }
    }

    private func waitFor(_ what: String, timeout: TimeInterval = 10, _ condition: () async throws -> Bool) async rethrows {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await condition() { break }
            try? await Task.sleep(for: .milliseconds(150))
        }
        let met = try await condition()
        XCTAssertTrue(met, what)
    }

    private func barSays(_ app: XCUIApplication, _ value: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND value == %@", "field-fill-bar", value))
            .firstMatch.waitForExistence(timeout: 15)
    }

    func testBlanksAreFoundTypedIntoAndTicked() async throws {
        let (app, store, page) = try await open()
        defer { app.terminate() }
        findFields(app)
        XCTAssertTrue(barSays(app, "Fields: 5"), "three lines and two boxes were not found")
        let name = app.buttons["field-fill-0"]
        XCTAssertEqual(name.label, "Full name")
        XCTAssertEqual(app.buttons["field-fill-3"].label, "Yes")
        snap(app, "found")

        // Typed on the first line.
        name.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "no keyboard for the blank")
        app.typeText("Ana Lopez")
        // A tap on a box finishes the words and ticks it.
        app.buttons["field-fill-3"].tap()
        try await waitFor("the words and the tick were not both saved") {
            Set(try await texts(store, page).map(\.text)) == ["Ana Lopez", DetectedFormField.tick]
        }
        let saved = try await texts(store, page)
        let words = try XCTUnwrap(saved.first { $0.text == "Ana Lopez" })
        // "Full name:"'s line is drawn 145 points down the page.
        XCTAssertTrue(words.frame.minY >= 120 && words.frame.minY <= 146, "the words are not on the line: \(words.frame)")
        XCTAssertGreaterThanOrEqual(words.frame.minX, 140)
        let tick = try XCTUnwrap(saved.first { $0.text == DetectedFormField.tick })
        XCTAssertLessThan(abs(tick.frame.midX - 77) + abs(tick.frame.midY - 268), 4, "the tick is not in the box: \(tick.frame)")

        // Filled, their outlines go.
        XCTAssertTrue(barSays(app, "Fields: 3"), "the filled fields are still outlined")
        XCTAssertFalse(app.buttons["field-fill-0"].exists)
        XCTAssertFalse(app.buttons["field-fill-3"].exists)
        snap(app, "filled")

        app.buttons["field-fill-done"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["field-fill-bar"].waitForNonExistence(timeout: 5))
    }

    func testFindFieldsInFrenchAndSpanish() async throws {
        for (language, find, hint) in [("fr", "Trouver les champs à remplir", "Touchez un champ"),
                                       ("es", "Buscar campos para rellenar", "Toca un campo")] {
            let (app, _, _) = try await open(language: language)
            XCTAssertEqual(findFields(app), find, language)
            let bar = app.descendants(matching: .any)["field-fill-bar"]
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", hint)).firstMatch
                .waitForExistence(timeout: 15), "\(language): no hint in the bar")
            XCTAssertLessThanOrEqual(bar.frame.maxX, app.frame.maxX, "\(language): the bar runs off the screen")
            snap(app, "bar-\(language)")
            app.terminate()
        }
    }
}
