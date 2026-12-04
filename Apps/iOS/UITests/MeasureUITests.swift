import XCTest
import PaperTackCore
import PaperTackStore

/// Measuring a drawing: Document Tools → Measure, a scale of 1 in = 10 ft,
/// a distance from two taps and an area from three corners, each saved as
/// marks with its label, and Undo taking the last one away.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class MeasureUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-measure-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func openPlan(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-measure-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Ground floor plan"]),
                                           kind: .pdf, originalFilename: "Plan.pdf")
        let item = try await store.createItem(kind: .document, name: "Plan", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let page = try await store.pages(of: item.id)[0].id
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Plan",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store, page)
    }

    private func startMeasuring(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let measure = app.buttons["utilities-measure"]
        app.revealInDocumentTools(measure, file: file, line: line)
        measure.tap()
        XCTAssertTrue(app.descendants(matching: .any)["measure-bar"].waitForExistence(timeout: 10),
                      "no measure bar", file: file, line: line)
    }

    /// A tap at a point of the page, in the PDF's own points from its top-left.
    private func tap(_ x: Double, _ y: Double, in app: XCUIApplication) {
        app.images["document-page-image"].coordinate(withNormalizedOffset: CGVector(dx: x / 612, dy: y / 792)).tap()
    }

    private func labels(_ store: LibraryStore, _ page: PageID) async throws -> [String] {
        try await store.objects(on: page).compactMap { if case .text(let box) = $0.payload { box.text } else { nil } }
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

    /// Replaces what a number field holds with `text`, once the field has the
    /// keyboard. On iPad the scale sheet slides up when the keyboard docks,
    /// and a tap on the second field during that slide left the first one
    /// focused: the typing then failed with "no keyboard focus" (2026-12-03).
    private func retype(_ field: XCUIElement, _ text: String) {
        for _ in 0..<3 {
            field.tap()
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let current = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 3) + text)
    }

    func testMeasureADistanceAndAnAreaAtAScale() async throws {
        let (app, store, page) = try await openPlan()
        defer { app.terminate() }
        startMeasuring(app)

        // 1 in on paper = 10 ft.
        app.buttons["measure-scale"].tap()
        let paper = app.textFields["measure-paper-length"]
        XCTAssertTrue(paper.waitForExistence(timeout: 5), "no scale sheet")
        retype(paper, "1")
        // Paper units run mm, cm, in; inches is the third.
        app.segmentedControls["measure-paper-unit"].buttons.element(boundBy: 2).tap()
        retype(app.textFields["measure-real-length"], "10")
        app.buttons["Imperial"].tap()
        // Imperial units run in, ft, yd, mi; feet is the second.
        app.segmentedControls["measure-real-unit"].buttons.element(boundBy: 1).tap()
        app.buttons["measure-scale-done"].tap()
        XCTAssertTrue(paper.waitForNonExistence(timeout: 5))
        XCTAssertTrue((app.buttons["measure-scale"].value as? String ?? "").contains("10"), "the scale was not kept")

        // Distance: 180 points = 2.5 in = 25 ft. Measure keeps its last kind
        // between openings (`measure.kind`), and this test ends on Area: on
        // the next run on the same simulator the two taps began an outline,
        // nothing was saved and the area came out at 324.48 sq ft.
        app.segmentedControls["measure-kind"].buttons["Distance"].tap()
        tap(100, 400, in: app)
        tap(280, 400, in: app)
        try await waitFor("the distance was not saved") { try await labels(store, page).count == 1 }
        let distance = try await labels(store, page).first ?? ""
        XCTAssertTrue(distance.contains("25") && distance.contains("ft"), "label: \(distance)")
        snap(app, "distance")

        // Area: 1 in × 1.5 in on paper = 150 ft².
        app.segmentedControls["measure-kind"].buttons["Area"].tap()
        tap(100, 500, in: app)
        tap(172, 500, in: app)
        tap(172, 608, in: app)
        tap(100, 608, in: app)
        app.buttons["measure-finish"].tap()
        try await waitFor("the area was not saved") { try await labels(store, page).count == 2 }
        let area = try await labels(store, page).last ?? ""
        XCTAssertTrue(area.contains("150"), "label: \(area)")
        snap(app, "area")

        let undo = app.buttons["notebook-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        try await waitFor("Undo did not take the area away") { try await labels(store, page).count == 1 }

        app.buttons["measure-done"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["measure-bar"].waitForNonExistence(timeout: 5))
    }

    func testMeasureInFrenchAndSpanish() async throws {
        for (language, tool, area) in [("fr", "Mesurer", "Surface"), ("es", "Medir", "Área")] {
            let (app, _, _) = try await openPlan(language: language)
            let measure = app.buttons["utilities-measure"]
            app.revealInDocumentTools(measure)
            XCTAssertEqual(measure.label, tool, language)
            measure.tap()
            let bar = app.descendants(matching: .any)["measure-bar"]
            XCTAssertTrue(bar.waitForExistence(timeout: 10), "\(language): no measure bar")
            XCTAssertTrue(app.segmentedControls["measure-kind"].buttons[area].exists, "\(language): no \(area)")
            XCTAssertLessThanOrEqual(bar.frame.maxX, app.frame.maxX, "\(language): the bar runs off the screen")
            snap(app, "bar-\(language)")
            app.terminate()
        }
    }
}
