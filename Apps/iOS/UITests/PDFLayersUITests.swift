import XCTest
import PaperNestCore
import PaperNestStore

/// Document Tools → Layers in the app: a plan's layers listed as the file
/// has them, a layer hidden and another shown and the page redrawn without
/// and with them (read from the page's own pixels), the choice still there
/// when the sheet opens again, put back with one button, and the tool in
/// French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class PDFLayersUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-layers-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func open(language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papernest-layers-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.layeredPDF(.direct), kind: .pdf, originalFilename: "Plan.pdf")
        _ = try await store.createItem(kind: .document, name: "Plan", pages: [
            .init(sourceSize: CGSize(width: 300, height: 100), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Plan",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return app
    }

    /// Opens Document Tools → Layers; returns the tool's label.
    @discardableResult
    private func openLayers(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> String {
        let tool = app.buttons["utilities-layers"]
        app.revealInDocumentTools(tool, file: file, line: line)
        let label = tool.label
        tool.tap()
        XCTAssertTrue(app.descendants(matching: .any)["layers-list"].waitForExistence(timeout: 15),
                      "the layers did not list", file: file, line: line)
        return label
    }

    /// A switch's own knob, at the trailing end of its row: a tap on the
    /// label of a row does nothing. Tapped once more if the first changed nothing.
    private func flip(_ toggle: XCUIElement) {
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if (toggle.value as? String) == before {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
    }

    private enum Colour { case red, green, blue, grey, other }

    /// What the page shows at the middle of each layer's square: Walls at a
    /// sixth of the way across, Câblage at half, Notes at five sixths.
    private func page(_ app: XCUIApplication) throws -> [Colour] {
        let image = try XCTUnwrap(app.images["document-page-image"].screenshot().image.cgImage)
        let width = image.width, height = image.height
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return [1.0 / 6, 0.5, 5.0 / 6].map { fraction in
            let at = ((height / 2) * width + Int(Double(width) * fraction)) * 4
            let (r, g, b) = (Int(pixels[at]), Int(pixels[at + 1]), Int(pixels[at + 2]))
            if r > 180, g < 110, b < 110 { return .red }
            if g > 150, r < 110, b < 140 { return .green }
            if b > 180, r < 110, g < 140 { return .blue }
            if abs(r - g) < 16, abs(g - b) < 16, r > 180, r < 250 { return .grey }
            return .other
        }
    }

    private func waitForPage(_ app: XCUIApplication, _ expected: [Colour], _ what: String,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        var seen: [Colour] = []
        for _ in 0..<40 {
            seen = try page(app)
            if seen == expected { return }
            usleep(250_000)
        }
        XCTFail("\(what): the page shows \(seen)", file: file, line: line)
    }

    func testALayerIsHiddenAnotherShownAndBothPutBack() async throws {
        let app = try await open()
        defer { app.terminate() }
        try waitForPage(app, [.red, .grey, .blue], "as the file has it, Câblage hidden")
        openLayers(app)
        let walls = app.switches["layer-0-0"], wiring = app.switches["layer-0-1"], notes = app.switches["layer-0-2"]
        XCTAssertTrue(walls.waitForExistence(timeout: 5))
        XCTAssertEqual([walls, wiring].map(\.label), ["Walls", "Câblage"])
        XCTAssertTrue(notes.label.hasPrefix("Notes") && notes.label.contains("Locked"), "Notes, locked: \(notes.label)")
        XCTAssertEqual([walls, wiring, notes].map { $0.value as? String }, ["1", "0", "1"])
        XCTAssertFalse(notes.isEnabled, "a locked layer can be switched")
        XCTAssertFalse(app.buttons["layers-reset-0"].isEnabled, "nothing to put back yet")
        XCTAssertTrue(app.staticTexts["Layers are shown or hidden on screen only, while this document is open. Exports and prints show them as the file has them."].exists)
        snap(app, "listed")

        flip(walls)
        XCTAssertEqual(walls.value as? String, "0", "Walls did not switch off")
        flip(wiring)
        XCTAssertEqual(wiring.value as? String, "1", "Câblage did not switch on")
        app.buttons["layers-done"].tap()
        try waitForPage(app, [.grey, .green, .blue], "Walls hidden and Câblage shown")
        snap(app, "changed")

        // Still chosen when the sheet opens again; one button puts it back.
        openLayers(app)
        XCTAssertEqual(app.switches["layer-0-0"].value as? String, "0")
        XCTAssertEqual(app.switches["layer-0-1"].value as? String, "1")
        let reset = app.buttons["layers-reset-0"]
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertEqual(app.switches["layer-0-0"].value as? String, "1", "Walls not back")
        XCTAssertEqual(app.switches["layer-0-1"].value as? String, "0", "Câblage not back")
        app.buttons["layers-done"].tap()
        try waitForPage(app, [.red, .grey, .blue], "the file's own layers again")
    }

    func testAPDFWithoutLayersSaysSo() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papernest-layers-none-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Lease"]), kind: .pdf, originalFilename: "Lease.pdf")
        _ = try await store.createItem(kind: .document, name: "Lease", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Lease", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30))
        let tool = app.buttons["utilities-layers"]
        app.revealInDocumentTools(tool)
        tool.tap()
        XCTAssertTrue(app.descendants(matching: .any)["layers-empty"].waitForExistence(timeout: 15), "no empty state")
    }

    func testTheLayersToolInFrenchAndSpanish() async throws {
        for (language, name) in [("fr", "Calques"), ("es", "Capas")] {
            let app = try await open(language: language)
            XCTAssertEqual(openLayers(app), name, language)
            let walls = app.switches["layer-0-0"]
            XCTAssertTrue(walls.waitForExistence(timeout: 5), language)
            XCTAssertLessThanOrEqual(walls.frame.maxX, app.frame.maxX, "\(language): the switch runs off the screen")
            snap(app, "list-\(language)")
            app.terminate()
        }
    }
}
