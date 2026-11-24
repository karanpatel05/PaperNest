import XCTest
import PaperNestCore
import PaperNestStore

/// Today's date and a printed name placed with a signature, end to end: the
/// switches under the placement preview, the name starting as the saved
/// signature's, and the page holding the ink and two typed lines afterwards,
/// read back from the library. Each test makes its own library. Screenshots:
/// `/tmp/pn-sigcaption-shots`.
@MainActor final class SignatureCaptionUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func seed() async throws -> (URL, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papernest-sigcaption-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let lease = try await store.createItem(kind: .notebook, name: "Lease", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        try await store.saveSignature(SavedSignature(name: "Ana Ruiz", strokes: [
            InkStroke(tool: .pen, color: .black, width: 0.02, points: [InkPoint(x: 0, y: 0.2), InkPoint(x: 1, y: 0)]),
        ]))
        let pages = try await store.pages(of: lease.id)
        return (directory, store, try XCTUnwrap(pages.first).id)
    }

    private func launch(_ directory: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Lease", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-sigcaption-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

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
        XCTAssertTrue(app.descendants(matching: .any)["signature-preview"].firstMatch.waitForExistence(timeout: 10),
                      "the saved signature is not chosen", file: file, line: line)
    }

    /// Scrolls the panel (not the page beside it on iPad) until the row can
    /// be tapped above the panel's footer. Dragged along the panel's leading
    /// edge: in the middle, the placement preview takes a drag to move the
    /// signature rather than scroll.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let panel = app.scrollViews.containing(NSPredicate(format: "identifier == %@", "signature-preview")).firstMatch
        let place = app.buttons["signature-place"]
        func inSight() -> Bool {
            element.exists && element.isHittable && (!place.exists || element.frame.maxY < place.frame.minY - 8)
        }
        for _ in 0..<8 where !inSight() {
            guard panel.exists else { app.swipeUp(velocity: .slow); continue }
            panel.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: panel.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(inSight(), "\(element) is out of reach", file: file, line: line)
    }

    private func switchOn(_ toggle: XCUIElement) {
        if (toggle.value as? String) != "1" { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
    }

    func testTheDateAndPrintedNameArePlacedUnderTheSignature() async throws {
        let (directory, store, page) = try await seed()
        let app = launch(directory)
        defer { app.terminate() }
        openSignPanel(app)
        let date = app.switches["signature-add-date"], name = app.switches["signature-add-name"]
        reveal(name, in: app)
        switchOn(date)
        switchOn(name)
        XCTAssertEqual(date.value as? String, "1")
        XCTAssertEqual(name.value as? String, "1")
        let printed = app.textFields["signature-printed-name"]
        reveal(printed, in: app)
        XCTAssertEqual(printed.value as? String, "Ana Ruiz", "the name does not start as the signature's")
        snap(app, "captions")
        let before = Date().formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "en_US")))
        app.buttons["signature-place"].tap()
        XCTAssertTrue(app.buttons["signature-place"].waitForNonExistence(timeout: 15), "the panel stayed open")
        let after = Date().formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "en_US")))

        var objects: [PageObject] = []
        for _ in 0..<50 {
            objects = try await store.objects(on: page)
            if objects.count >= 3 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let words = objects.compactMap { object -> String? in if case .text(let box) = object.payload { box.text } else { nil } }
        XCTAssertEqual(objects.count, 3, "the signature and its two lines")
        XCTAssertEqual(words.first, "Ana Ruiz")
        XCTAssertTrue([before, after].contains(words.last ?? ""), "\(words.last ?? "nil") is not today")
    }

    /// The switches in French on a phone, whole and reachable.
    func testTheSwitchesInFrench() async throws {
        let (directory, _, _) = try await seed()
        let app = launch(directory, language: "fr")
        defer { app.terminate() }
        openSignPanel(app)
        let date = app.switches["signature-add-date"]
        reveal(app.switches["signature-add-name"], in: app)
        XCTAssertEqual(date.label, "Ajouter la date du jour")
        switchOn(date)
        snap(app, "captions-fr")
    }
}
