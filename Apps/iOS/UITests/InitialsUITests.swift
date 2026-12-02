import XCTest
import PaperTackCore
import PaperTackStore

/// Initials in the Sign panel, end to end: the switch at the top lists the
/// saved ones of its kind; initials are drawn, saved and placed as ink on the
/// page, kept in the library as initials beside the signature, and listed
/// under Initials when the panel opens again. Each test makes its own
/// library. Screenshots: `/tmp/pn-initials-shots`.
@MainActor final class InitialsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private struct Seeded {
        let directory: URL
        let store: LibraryStore
        let page: PageID
        let signature: String
    }

    /// "Lease": one blank page, and a saved signature "Mine".
    private func seed() async throws -> Seeded {
        let directory = URL(fileURLWithPath: "/tmp/papertack-initials-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let lease = try await store.createItem(kind: .notebook, name: "Lease", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let mine = SavedSignature(name: "Mine", strokes: [
            InkStroke(tool: .pen, color: .black, width: 0.02, points: [InkPoint(x: 0, y: 0.2), InkPoint(x: 1, y: 0)]),
        ])
        try await store.saveSignature(mine)
        let pages = try await store.pages(of: lease.id)
        return Seeded(directory: directory, store: store, page: try XCTUnwrap(pages.first).id, signature: mine.id)
    }

    private func launch(_ directory: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Lease", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-initials-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// The notebook open (from Home if the launch option missed it), then
    /// the Sign panel.
    private func openSignPanel(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let pen = app.buttons["studio-tool-pen"]
        if !pen.waitForExistence(timeout: 20) {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lease")).firstMatch
            if row.exists { row.tap() }
        }
        XCTAssertTrue(pen.waitForExistence(timeout: 20), "the notebook did not open", file: file, line: line)
        let sign = app.buttons["editor-signature"]
        app.revealInDocumentTools(sign, file: file, line: line)
        sign.tap()
        XCTAssertTrue(app.segmentedControls["signature-kind"].waitForExistence(timeout: 10), "no Signature/Initials switch",
                      file: file, line: line)
    }

    private func segment(_ app: XCUIApplication, _ index: Int) -> XCUIElement {
        app.segmentedControls["signature-kind"].buttons.element(boundBy: index)
    }

    func testDrawSaveAndPlaceInitialsBesideASavedSignature() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory)
        defer { app.terminate() }
        openSignPanel(app)

        // Signature first: the saved one is listed.
        let mine = app.buttons["signature-select-\(seeded.signature)"]
        XCTAssertTrue(mine.waitForExistence(timeout: 10), "the saved signature is not listed")
        XCTAssertTrue(segment(app, 0).isSelected)

        // Initials: none saved, so it starts a drawing, and the signature is not listed.
        segment(app, 1).tap()
        XCTAssertTrue(segment(app, 1).isSelected)
        XCTAssertTrue(mine.waitForNonExistence(timeout: 5), "a signature listed under Initials")
        let canvas = app.descendants(matching: .any)["signature-canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "no drawing area for new initials")
        XCTAssertEqual(canvas.label, "Draw Your Initials")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.25)))
        let name = app.textFields["signature-name"]
        name.tap()
        name.typeText("AR")
        let save = app.buttons["signature-save"]
        XCTAssertEqual(save.label, "Save Initials")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.descendants(matching: .any)["signature-preview"].firstMatch.waitForExistence(timeout: 10))
        snap(app, "initials-preview")
        let place = app.buttons["signature-place"]
        XCTAssertEqual(place.label, "Place Initials")
        place.tap()
        XCTAssertTrue(place.waitForNonExistence(timeout: 15), "the panel stayed open")

        // In the library: initials beside the signature, and ink on the page.
        var stored: [SavedSignature] = []
        for _ in 0..<50 {
            stored = try await seeded.store.signatures()
            if stored.count == 2 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(stored.map(\.kind), [.signature, .initials])
        XCTAssertEqual(stored.last?.name, "AR")
        let objects = try await seeded.store.objects(on: seeded.page)
        XCTAssertEqual(objects.count, 1, "the initials were not placed as one stroke of ink")

        // Opened again: Initials lists AR, Signature lists Mine.
        openSignPanelAgain(app)
        XCTAssertTrue(mine.waitForExistence(timeout: 10))
        segment(app, 1).tap()
        let ar = app.buttons["signature-select-\(try XCTUnwrap(stored.last?.id))"]
        XCTAssertTrue(ar.waitForExistence(timeout: 10), "the saved initials are not listed under Initials")
        XCTAssertFalse(mine.exists)
        snap(app, "initials-listed")
    }

    private func openSignPanelAgain(_ app: XCUIApplication) {
        let sign = app.buttons["editor-signature"]
        app.revealInDocumentTools(sign)
        sign.tap()
        XCTAssertTrue(app.segmentedControls["signature-kind"].waitForExistence(timeout: 10))
    }

    /// The switch and the empty Initials panel on a phone in French and
    /// Spanish: both segments whole, and the drawing area there.
    func testTheSwitchInFrenchAndSpanish() async throws {
        for (language, initials) in [("fr", "Initiales"), ("es", "Iniciales")] {
            let seeded = try await seed()
            let app = launch(seeded.directory, language: language)
            openSignPanel(app)
            XCTAssertEqual(segment(app, 1).label, initials, "\(language)")
            segment(app, 1).tap()
            XCTAssertTrue(app.descendants(matching: .any)["signature-canvas"].firstMatch.waitForExistence(timeout: 10),
                          "\(language): no drawing area")
            snap(app, "switch-\(language)")
            app.terminate()
        }
    }
}
