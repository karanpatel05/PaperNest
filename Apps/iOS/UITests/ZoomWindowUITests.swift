import XCTest
import PaperTackCore
import PaperTackStore

/// The zoom window for handwriting, end to end: the strip along the foot
/// shows the box on the page magnified; a stroke written in it is stored
/// small, inside the box; Move On, New Line, Zoom In and a stroke ending in
/// the strip's right edge move the box; writing straight on the page still
/// works with the strip open. Each test makes its own library.
/// Screenshots: `/tmp/pn-zoomwindow-shots`.
@MainActor final class ZoomWindowUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// "Journal": one empty lined page, 600 × 800 points.
    private func seed() async throws -> (URL, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-zoomwindow-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Journal", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined)),
        ], assets: [])
        return (directory, store, try await store.pages(of: item.id)[0].id)
    }

    private func launch(_ directory: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Journal", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-zoomwindow-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// The pen in hand, and on iPad a finger that draws, as the Simulator
    /// has no pencil (as `AppUITests` does it).
    private func takeUpThePen(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let pen = app.buttons["studio-tool-pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 30), "the notebook did not open", file: file, line: line)
        pen.tap()
        guard isPad else { return }
        app.buttons["studio-tool-settings"].tap()
        let finger = app.switches["studio-finger-drawing"]
        for _ in 0..<6 where !finger.isHittable {
            let form = app.scrollViews["tool-panel-scroll"]
            let frame = form.frame.intersection(app.frame)
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.maxX - 8, dy: frame.maxY - 40))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)))
        }
        XCTAssertTrue(finger.waitForExistence(timeout: 5), file: file, line: line)
        finger.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        wait(for: [expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: finger)], timeout: 5)
        app.buttons["Done"].tap()
    }

    /// The box's "x, y, width" in page points, from its frame on the page.
    private func box(_ app: XCUIApplication) -> [Int] {
        let frame = app.descendants(matching: .any)["zoom-window-frame"].firstMatch
        guard frame.exists, let value = frame.value as? String else { return [] }
        return value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    private func waitForBox(_ app: XCUIApplication, _ expected: [Int], seconds: TimeInterval = 5,
                            file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, box(app) != expected { usleep(100_000) }
        XCTAssertEqual(box(app), expected, file: file, line: line)
    }

    private func strokes(_ store: LibraryStore, _ page: PageID, count: Int) async throws -> [PageObject] {
        var found = try await store.objects(on: page)
        for _ in 0..<100 where found.count < count {
            try await Task.sleep(for: .milliseconds(100))
            found = try await store.objects(on: page)
        }
        return found
    }

    private func drag(_ element: XCUIElement, from: CGVector, to: CGVector) {
        element.coordinate(withNormalizedOffset: from)
            .press(forDuration: 0.05, thenDragTo: element.coordinate(withNormalizedOffset: to))
    }

    func testWritingInTheStripLandsSmallInsideTheBoxAndTheBoxMovesOn() async throws {
        let (directory, store, page) = try await seed()
        let app = launch(directory)
        defer { app.terminate() }
        takeUpThePen(app)

        let toggle = app.buttons["studio-zoom-window"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no Zoom Window button")
        toggle.tap()
        let strip = app.descendants(matching: .any)["zoom-window-canvas"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5), "the strip did not open")
        XCTAssertEqual(toggle.value as? String, "Selected")
        // A new box: the top-left margin, 35% of the page's width.
        waitForBox(app, [36, 36, 210])
        let aspect = strip.frame.width / strip.frame.height
        let height = 210 / aspect
        snap(app, "open")

        // Across the middle of the strip: stored small, inside the box.
        drag(strip, from: CGVector(dx: 0.1, dy: 0.5), to: CGVector(dx: 0.5, dy: 0.6))
        let first = try await strokes(store, page, count: 1)
        XCTAssertEqual(first.count, 1, "the stroke written in the strip was not saved")
        if case .ink(let ink)? = first.first?.payload, let start = ink.points.first, let end = ink.points.last {
            let rect = CGRect(x: 36, y: 36, width: 210, height: height).insetBy(dx: -2, dy: -2)
            XCTAssertTrue(ink.points.allSatisfy { rect.contains(CGPoint(x: $0.x, y: $0.y)) }, "written outside the box")
            XCTAssertEqual(start.x, 36 + 0.1 * 210, accuracy: 4)
            XCTAssertEqual(end.x, 36 + 0.5 * 210, accuracy: 4)
        } else {
            XCTFail("not ink")
        }
        waitForBox(app, [36, 36, 210], seconds: 1.5)  // the middle of the strip does not move it on
        snap(app, "written")

        // The buttons.
        app.buttons["zoom-window-next"].tap()
        waitForBox(app, [183, 36, 210])
        app.buttons["zoom-window-newline"].tap()
        let secondLine = Int((36 + height).rounded())
        waitForBox(app, [36, secondLine, 210])
        app.buttons["zoom-window-back"].tap()
        waitForBox(app, [354, 36, 210], seconds: 5)
        app.buttons["zoom-window-newline"].tap()
        waitForBox(app, [36, secondLine, 210])

        // A stroke that ends in the strip's right edge moves the box on.
        drag(strip, from: CGVector(dx: 0.55, dy: 0.5), to: CGVector(dx: 0.93, dy: 0.55))
        _ = try await strokes(store, page, count: 2)
        waitForBox(app, [183, secondLine, 210], seconds: 6)
        snap(app, "moved-on")

        // Zoom In makes the box smaller, so the strip magnifies more.
        app.buttons["zoom-window-zoom-in"].tap()
        waitForBox(app, [183, secondLine, 168])

        // Writing straight on the page still works with the strip open.
        let pageCanvas = app.descendants(matching: .any)["ink-canvas"].firstMatch
        XCTAssertTrue(pageCanvas.exists, "the page's own canvas went")
        drag(pageCanvas, from: CGVector(dx: 0.3, dy: 0.4), to: CGVector(dx: 0.6, dy: 0.42))
        let all = try await strokes(store, page, count: 3)
        XCTAssertEqual(all.count, 3, "a stroke on the page was not saved beside the strip's")
        XCTAssertFalse(app.alerts.firstMatch.exists, "an error was shown")

        // Close: the strip and the box go; the strokes stay.
        app.buttons["zoom-window-close"].tap()
        XCTAssertTrue(strip.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["zoom-window-frame"].exists)
        XCTAssertEqual(toggle.value as? String, "Not selected")
        let kept = try await store.objects(on: page)
        XCTAssertEqual(kept.count, 3)
    }

    /// In a notebook of two pages the box goes down page 1 line by line and
    /// stays on page 1, though the page scrolls to keep it in view.
    func testTheBoxStaysOnItsPageAsItGoesDown() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-zoomwindow-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let lined = LibraryStore.NewPage(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined))
        _ = try await store.createItem(kind: .notebook, name: "Journal", pages: [lined, lined], assets: [])
        let app = launch(directory)
        defer { app.terminate() }
        takeUpThePen(app)
        app.buttons["studio-zoom-window"].tap()
        let strip = app.descendants(matching: .any)["zoom-window-canvas"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        waitForBox(app, [36, 36, 210])
        let page = app.images["document-page-image"]
        var lastY = 36
        for line in 1...16 {
            app.buttons["zoom-window-newline"].tap()
            usleep(400_000)
            let now = box(app)
            XCTAssertEqual(now.first, 36, "line \(line): the box left the margin or its page: \(now)")
            guard now.count == 3 else { XCTFail("line \(line): no box on the page"); break }
            XCTAssertGreaterThanOrEqual(now[1], lastY, "line \(line): the box went back up: \(now)")
            XCTAssertEqual(page.label, "Page 1 of 2", "line \(line): the page changed")
            lastY = now[1]
        }
        XCTAssertGreaterThan(lastY, 600, "the box did not reach the foot of page 1")
        snap(app, "foot-of-page-1")
    }

    /// Undo takes back a stroke written in the strip, and the strip shows it gone.
    func testUndoTakesBackAStrokeWrittenInTheStrip() async throws {
        let (directory, store, page) = try await seed()
        let app = launch(directory)
        defer { app.terminate() }
        takeUpThePen(app)
        app.buttons["studio-zoom-window"].tap()
        let strip = app.descendants(matching: .any)["zoom-window-canvas"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        drag(strip, from: CGVector(dx: 0.2, dy: 0.4), to: CGVector(dx: 0.45, dy: 0.6))
        let written = try await strokes(store, page, count: 1)
        XCTAssertEqual(written.count, 1)
        let undo = app.buttons["notebook-undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        await fulfillment(of: [expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: undo)], timeout: 5)
        undo.tap()
        var left = try await store.objects(on: page)
        for _ in 0..<50 where !left.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
            left = try await store.objects(on: page)
        }
        XCTAssertTrue(left.isEmpty, "Undo left the stroke")
        let cleared = NSPredicate(format: "value == %@", "0 strokes")
        await fulfillment(of: [expectation(for: cleared, evaluatedWith: strip)], timeout: 5)
    }
}
