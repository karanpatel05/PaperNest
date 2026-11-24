import XCTest
import PaperNestCore
import PaperNestStore

/// Tape for studying: a strip over the words, tapped to show what is under it
/// and tapped again to cover it; and the highlighter's Tape style offered.
/// What tape draws and that exports leave it out are proved by
/// `TapeRenderTests` and `TapeExportTests`.
@MainActor final class TapeUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-tape-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A one-page PDF of notes with a strip of tape over its first line.
    private func openNotes(language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papernest-tape-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Mitochondria is the powerhouse"]),
                                           kind: .pdf, originalFilename: "Biology.pdf")
        let item = try await store.createItem(kind: .document, name: "Biology", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let page = try await store.pages(of: item.id)[0]
        try await store.saveObject(PageObject(pageID: page.id, zKey: "t", payload: .ink(InkStroke(
            tool: .highlighter, color: RGBAColor(red: 0.95, green: 0.7, blue: 0.15), width: 30,
            points: [InkPoint(x: 60, y: 134), InkPoint(x: 400, y: 134)], cap: .flat, isTape: true)), modifiedAt: Date()))
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Biology",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return app
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    func testTappingTapeShowsWhatIsUnderItAndTappingAgainCoversIt() async throws {
        let app = try await openNotes()
        defer { app.terminate() }
        let strip = app.descendants(matching: .any)["tape-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 15), "no tape on the page")
        XCTAssertEqual(value(strip), "Hidden", "a document opens with its tape down")
        snap(app, "hidden")
        strip.tap()
        let shown = NSPredicate(format: "value == %@", "Shown")
        await fulfillment(of: [expectation(for: shown, evaluatedWith: strip)], timeout: 5)
        snap(app, "shown")
        strip.tap()
        let hidden = NSPredicate(format: "value == %@", "Hidden")
        await fulfillment(of: [expectation(for: hidden, evaluatedWith: strip)], timeout: 5)
    }

    func testTapeReadsInFrenchAndSpanish() async throws {
        for (language, name, hidden, shown) in [("fr", "Ruban", "Masqué", "Visible"), ("es", "Cinta", "Oculto", "Visible")] {
            let app = try await openNotes(language: language)
            let strip = app.descendants(matching: .any)["tape-strip"]
            XCTAssertTrue(strip.waitForExistence(timeout: 15), "\(language): no tape")
            XCTAssertEqual(strip.label, name, language)
            XCTAssertEqual(value(strip), hidden, language)
            strip.tap()
            await fulfillment(of: [expectation(for: NSPredicate(format: "value == %@", shown), evaluatedWith: strip)], timeout: 5)
            app.terminate()
        }
    }

    /// The highlighter offers Tape among its styles, and choosing it sticks.
    func testTheHighlighterOffersTape() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papernest-tape-style-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        _ = try await store.createItem(kind: .notebook, name: "Study", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Study", "-AppleLanguages", "(en)"]
        app.launch()
        defer { app.terminate() }
        let highlighter = app.buttons["studio-tool-highlighter"]
        XCTAssertTrue(highlighter.waitForExistence(timeout: 30), "the notebook did not open")
        highlighter.tap()
        let tape = app.buttons["highlighter-style-tape"]
        if !tape.waitForExistence(timeout: 5) { highlighter.tap() }
        XCTAssertTrue(tape.waitForExistence(timeout: 5), "no Tape among the highlighter's styles")
        for _ in 0..<4 where !tape.isHittable { app.swipeUp(velocity: .slow) }
        tape.tap()
        XCTAssertTrue(tape.isSelected || (tape.value as? String) == "Selected", "Tape was not chosen")
        snap(app, "style")
    }
}
