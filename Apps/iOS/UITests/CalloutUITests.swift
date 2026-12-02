import XCTest
import PaperTackCore
import PaperTackStore

/// Insert → Callout in the app: a tap marks the spot, the words are typed
/// beside it and saved with it, the spot is dragged somewhere else, and the
/// tool's name in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class CalloutUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-callout-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func open(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-callout-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Lease agreement"]), kind: .pdf,
                                           originalFilename: "Lease.pdf")
        let item = try await store.createItem(kind: .document, name: "Lease", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let page = try await store.pages(of: item.id)[0].id
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Lease",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store, page)
    }

    /// A point of the page, as fractions of its width and height.
    private func spot(_ x: Double, _ y: Double, in app: XCUIApplication) -> XCUICoordinate {
        app.images["document-page-image"].coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func callouts(_ store: LibraryStore, _ page: PageID) async throws -> [TextBox] {
        try await store.objects(on: page).compactMap { if case .text(let box) = $0.payload, box.callout != nil { box } else { nil } }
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

    /// Opens Insert → Callout; returns the tool's label.
    @discardableResult
    private func armCallout(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> String {
        let tool = app.buttons["utilities-insert-callout"]
        app.revealInDocumentTools(tool, file: file, line: line)
        let label = tool.label
        tool.tap()
        return label
    }

    func testACalloutIsPlacedTypedAndItsPointMoved() async throws {
        let (app, store, page) = try await open()
        defer { app.terminate() }
        armCallout(app)
        let placement = app.descendants(matching: .any)["inline-text-placement"]
        XCTAssertTrue(placement.waitForExistence(timeout: 10), "the page is not waiting for the callout's spot")
        XCTAssertEqual(placement.label, "Tap the spot the callout points to.")

        // The spot: 30% across, 60% down a 612 × 792 page.
        spot(0.3, 0.6, in: app).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "no keyboard for the callout's words")
        app.typeText("Sign here")
        XCTAssertTrue(app.descendants(matching: .any)["inline-text-callout-point"].exists, "no handle for the spot")
        snap(app, "typing")
        // A tap elsewhere finishes the words.
        spot(0.85, 0.95, in: app).tap()
        try await waitFor("the callout was not saved") { try await callouts(store, page).first?.text == "Sign here" }
        let found = try await callouts(store, page)
        let saved = try XCTUnwrap(found.first)
        let point = try XCTUnwrap(saved.callout)
        XCTAssertLessThan(abs(point.x - 183.6) + abs(point.y - 475.2), 12, "the spot is not where it was tapped: \(point)")
        XCTAssertFalse(saved.frame.contains(point), "the words cover the spot: \(saved.frame)")

        // Selected again, its spot dragged lower and to the left.
        let words = app.buttons.matching(identifier: "inline-text-object").firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        let handle = app.descendants(matching: .any)["inline-text-callout-point"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "no handle for the spot once selected")
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.3, thenDragTo: spot(0.2, 0.85, in: app), withVelocity: .slow, thenHoldForDuration: 0.2)
        try await waitFor("the spot did not move") {
            guard let moved = try await callouts(store, page).first?.callout else { return false }
            return abs(moved.x - 122.4) + abs(moved.y - 673.2) < 16
        }
        snap(app, "moved")
    }

    func testTheCalloutToolInFrenchAndSpanish() async throws {
        for (language, name) in [("fr", "Bulle"), ("es", "Globo")] {
            let (app, _, _) = try await open(language: language)
            XCTAssertEqual(armCallout(app), name, language)
            XCTAssertTrue(app.descendants(matching: .any)["inline-text-placement"].waitForExistence(timeout: 10),
                          "\(language): not waiting for the spot")
            app.terminate()
        }
    }
}
