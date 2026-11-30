import XCTest
import PaperNestCore
import PaperNestStore

/// Apple Pencil's double-tap and squeeze in the editor (iPad). XCUITest
/// cannot touch an Apple Pencil, so debug builds give four keys that stand
/// for it — ⌃⌥⌘E, P and C for a double-tap set to switch to the eraser,
/// switch to the last tool or show the colour palette, ⌃⌥⌘S for a squeeze —
/// and they go through `PencilInteractionHost.deliver`, the same way in as
/// UIKit's events. What this cannot prove is UIKit delivering a real
/// double-tap; the mapping of each Settings choice is tested on iOS in
/// `PencilActionMappingTests`.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class PencilShortcutsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-pencil-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func open(pdf: Bool = false, language: String = "en") async throws -> XCUIApplication {
        try XCTSkipUnless(isPad, "Apple Pencil is an iPad's")
        let directory = URL(fileURLWithPath: "/tmp/papernest-pencil-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        if pdf {
            let asset = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Lease agreement"]), kind: .pdf,
                                               originalFilename: "Lease.pdf")
            _ = try await store.createItem(kind: .document, name: "Pencil", pages: [
                .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
            ], assets: [asset])
        } else {
            _ = try await store.createItem(kind: .notebook, name: "Pencil", pages: [
                .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined)),
            ], assets: [])
        }
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Pencil",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["studio-tool-select"].waitForExistence(timeout: 30), "the document did not open")
        return app
    }

    /// A double-tap or squeeze, as the debug keys give it.
    private func pencil(_ key: String, in app: XCUIApplication) {
        app.typeKey(key, modifierFlags: [.control, .option, .command])
    }

    /// Waits for a tool on the toolbar to be the one in hand.
    private func assertInHand(_ tool: String, in app: XCUIApplication, _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["studio-tool-\(tool)"]
        for _ in 0..<40 where button.value as? String != "Selected" { usleep(100_000) }
        XCTAssertEqual(button.value as? String, "Selected", message, file: file, line: line)
    }

    func testADoubleTapSwitchesToTheEraserAndBack() async throws {
        let app = try await open()
        defer { app.terminate() }
        assertInHand("select", in: app, "a notebook opens with Select")
        pencil("e", in: app)
        assertInHand("eraser", in: app, "a double-tap did not pick up the eraser")
        XCTAssertEqual(app.buttons["studio-tool-select"].value as? String, "Not selected")
        pencil("e", in: app)
        assertInHand("select", in: app, "a second double-tap did not go back to Select")
        app.buttons["studio-tool-pen"].tap()
        assertInHand("pen", in: app, "the pen was not picked up from the toolbar")
        pencil("e", in: app)
        assertInHand("eraser", in: app, "no eraser from the pen")
        pencil("e", in: app)
        assertInHand("pen", in: app, "not back to the pen")
    }

    func testADoubleTapSwitchesToTheLastTool() async throws {
        let app = try await open()
        defer { app.terminate() }
        // Nothing in hand before Select yet: the pen.
        pencil("p", in: app)
        assertInHand("pen", in: app, "no pen from Select")
        pencil("p", in: app)
        assertInHand("select", in: app, "not back to Select")
        app.buttons["studio-tool-highlighter"].tap()
        assertInHand("highlighter", in: app, "the highlighter was not picked up")
        pencil("p", in: app)
        assertInHand("select", in: app, "not back to Select from the highlighter")
        pencil("p", in: app)
        assertInHand("highlighter", in: app, "not back to the highlighter")
    }

    func testADoubleTapShowsTheColoursAndASecondHidesThem() async throws {
        let app = try await open()
        defer { app.terminate() }
        let done = app.buttons["studio-settings-done"]
        pencil("c", in: app)
        assertInHand("pen", in: app, "Select has no colours: the pen should be picked up")
        XCTAssertTrue(done.waitForExistence(timeout: 5), "the pen's settings did not open")
        snap(app, "colours")
        pencil("c", in: app)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "a second double-tap did not close them")
        assertInHand("pen", in: app, "closing the colours put the pen down")
    }

    func testASqueezeShowsThePaletteAndAPickTakesTheTool() async throws {
        let app = try await open()
        defer { app.terminate() }
        let palette = app.descendants(matching: .any)["pencil-palette"]
        pencil("s", in: app)
        XCTAssertTrue(palette.waitForExistence(timeout: 5), "a squeeze did not bring up the palette")
        XCTAssertEqual(app.buttons["pencil-palette-select"].value as? String, "Selected", "the tool in hand is not shown")
        XCTAssertFalse(app.buttons["pencil-palette-settings"].exists, "settings offered for Select")
        snap(app, "palette")
        app.buttons["pencil-palette-highlighter"].tap()
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5), "the palette stayed up after a pick")
        assertInHand("highlighter", in: app, "the pick did not pick up the highlighter")

        pencil("s", in: app)
        XCTAssertTrue(palette.waitForExistence(timeout: 5))
        let settings = app.buttons["pencil-palette-settings"]
        XCTAssertTrue(settings.exists, "no settings for the highlighter")
        settings.tap()
        XCTAssertTrue(app.buttons["studio-settings-done"].waitForExistence(timeout: 5), "the highlighter's settings did not open")
        XCTAssertFalse(palette.exists)
        app.buttons["studio-settings-done"].tap()

        // A second squeeze puts it away.
        pencil("s", in: app)
        XCTAssertTrue(palette.waitForExistence(timeout: 5))
        pencil("s", in: app)
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5), "a second squeeze did not put the palette away")
        assertInHand("highlighter", in: app, "the squeezes changed the tool")
    }

    func testTheShortcutsWorkInAPDF() async throws {
        let app = try await open(pdf: true)
        defer { app.terminate() }
        pencil("e", in: app)
        assertInHand("eraser", in: app, "no eraser in a PDF")
        pencil("e", in: app)
        assertInHand("select", in: app, "not back to Select in a PDF")
    }

    func testThePaletteInFrenchAndSpanish() async throws {
        for (language, name, pen) in [("fr", "Outils Apple Pencil", "Stylo"), ("es", "Herramientas del Apple Pencil", "Lápiz")] {
            let app = try await open(language: language)
            pencil("s", in: app)
            let palette = app.descendants(matching: .any)["pencil-palette"]
            XCTAssertTrue(palette.waitForExistence(timeout: 5), language)
            XCTAssertEqual(palette.label, name, language)
            XCTAssertEqual(app.buttons["pencil-palette-pen"].label, pen, language)
            snap(app, "palette-\(language)")
            app.terminate()
        }
    }
}
