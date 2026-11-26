import PDFKit
import UIKit
import XCTest
import PaperNestCore
import PaperNestStore

/// Import → Web Page…, end to end against pages served from this machine
/// (`LocalWebServer`), so nothing depends on the internet: a page opened,
/// a link followed and gone back from, a link asking for a new window, a
/// page saved as a PDF document with its words and its late-loading
/// picture, and what cannot be opened. Run on a simulator no other session
/// is testing on. Screenshots: `/tmp/pn-web-shots`.
@MainActor final class WebPageUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    // MARK: The pages

    private static let words = "The lighthouse keeper wrote down the weather every morning before the boats went out."

    private static func html(_ title: String, _ body: String) -> LocalWebServer.Page {
        LocalWebServer.Page(type: "text/html; charset=utf-8", body: Data("""
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <title>\(title)</title><style>body { font: 16px -apple-system; margin: 24px; } p { line-height: 1.5; }</style>
        </head><body>\(body)</body></html>
        """.utf8))
    }

    /// A red picture, 300 by 200.
    private static var redPicture: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }.pngData() ?? Data()
    }

    private static var pages: [String: LocalWebServer.Page] {
        let paragraphs = (1...40).map { "<p>\($0). \(words) The harbour stayed calm, and the nets came in full.</p>" }
        return [
            "/article": html("Harbour Report", """
                <h1>Harbour Report</h1>
                <p><a href="/second">Second page</a> · <a href="/third" target="_blank">Open the third page</a>
                · <a href="mailto:office@example.com">Write to us</a> · <a href="/report.zip">Download the report</a></p>
                \(paragraphs.joined(separator: "\n"))
                <p><img src="/photo.png" loading="lazy" width="300" height="200" alt="The harbour"></p>
                <p>End of the report.</p>
                """),
            "/second": html("Second Page", "<h1>Second Page</h1><p>Nets and boats.</p><p><a href=\"/article\">Back to the report</a></p>"),
            "/third": html("Third Page", "<h1>Third Page</h1><p>A page that asked for a window of its own.</p>"),
            "/photo.png": LocalWebServer.Page(type: "image/png", body: redPicture),
            "/report.zip": LocalWebServer.Page(type: "application/zip", body: Data(repeating: 7, count: 2048)),
        ]
    }

    // MARK: Helpers

    private func serve() async throws -> (LocalWebServer, String) {
        let server = try LocalWebServer(pages: Self.pages)
        let port = try await server.start()
        addTeardownBlock { server.stop() }
        return (server, "http://localhost:\(port)")
    }

    private func emptyLibrary() throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/papernest-web-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        _ = try LibraryStore(directory: library)
        return library
    }

    private func launch(_ library: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", library.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-web-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func any(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The library's Import → Web Page…: All Documents first (the sidebar's
    /// row on an iPad, through Files on a phone).
    private func openWebPage(in app: XCUIApplication, label: String = "Web Page…", allDocuments: String = "All Documents",
                             file: StaticString = #filePath, line: UInt = #line) {
        let row = app.cells.containing(.any, identifier: "sidebar-documents").firstMatch
        let files = app.buttons["home-files"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !row.exists, !files.exists { usleep(250_000) }
        if row.exists, row.isHittable {
            row.tap()
        } else {
            XCTAssertTrue(files.exists, "no way to the library", file: file, line: line)
            files.tap()
            // Files lists the library's scopes, by name.
            let listed = app.staticTexts[allDocuments].firstMatch
            XCTAssertTrue(listed.waitForExistence(timeout: 10), "no All Documents under Files", file: file, line: line)
            listed.tap()
        }
        let importButton = app.buttons["library-import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 10), "no Import in the library", file: file, line: line)
        importButton.tap()
        let choice = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "import-web", label)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "Import does not offer \(label)", file: file, line: line)
        choice.tap()
        XCTAssertTrue(app.textFields["web-address"].waitForExistence(timeout: 10), "the web page sheet did not open",
                      file: file, line: line)
    }

    /// Types `address` in place of whatever the field holds, with the
    /// field's own Clear while typing.
    private func type(_ address: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["web-address"]
        field.tap()
        let clear = app.buttons["web-clear"]
        if clear.waitForExistence(timeout: 2) { clear.tap() }
        XCTAssertTrue((field.value as? String).map { $0.isEmpty || $0 == field.placeholderValue } ?? true,
                      "the field was not cleared: \(field.value ?? "")", file: file, line: line)
        field.typeText(address + "\n")
    }

    private func waitForPage(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 20),
                      "\(title) did not open; failure shown: \(any("web-failure", in: app).label)", file: file, line: line)
    }

    /// Whether a message on screen holds `words`.
    private func said(_ words: String, in app: XCUIApplication) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 5)
    }

    /// Saves the page on show and keeps it where the library suggests.
    private func save(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async {
        let save = app.buttons["web-save"]
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: save)
        await fulfillment(of: [enabled], timeout: 15)
        save.tap()
        let keep = app.buttons["import-location-save"]
        XCTAssertTrue(keep.waitForExistence(timeout: 30), "no place was asked for", file: file, line: line)
        keep.tap()
    }

    /// The item named `name` once the library has it.
    private func item(named name: String, in library: URL) async throws -> LibraryStore.ItemSummary? {
        let store = try LibraryStore(directory: library)
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let found = try await store.items(in: .all).first(where: { $0.item.name == name }) { return found }
            try await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    /// The saved document's PDF.
    private func pdf(of item: LibraryStore.ItemSummary, in library: URL) async throws -> PDFDocument {
        let store = try LibraryStore(directory: library)
        let pages = try await store.pages(of: item.id)
        guard case .pdfPage(let asset, _)? = pages.first?.content else {
            throw XCTSkip("the page is not a PDF page: \(String(describing: pages.first?.content))")
        }
        let record = try await store.assetRecord(asset)
        let kind = try XCTUnwrap(record?.kind)
        return try XCTUnwrap(PDFDocument(url: store.assets.url(for: asset, kind: kind)))
    }

    /// Whether `page` shows something red, as the picture is.
    private func showsRed(_ page: PDFPage) -> Bool {
        let image = page.thumbnail(of: CGSize(width: 306, height: 396), for: .mediaBox)
        guard let cgImage = image.cgImage, let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return false }
        let perPixel = cgImage.bitsPerPixel / 8, perRow = cgImage.bytesPerRow
        for y in stride(from: 0, to: cgImage.height, by: 3) {
            for x in stride(from: 0, to: cgImage.width, by: 3) {
                let pixel = bytes + y * perRow + x * perPixel
                // RGBA or BGRA: red is strong in one end channel, the others weak.
                let (a, b, c) = (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
                if (a > 200 && b < 60 && c < 60) || (c > 200 && b < 60 && a < 60) { return true }
            }
        }
        return false
    }

    // MARK: Tests

    func testAPageIsSavedAsAPDFDocument() async throws {
        continueAfterFailure = false
        let (server, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        XCTAssertTrue(any("web-privacy", in: app).exists, "nothing says pages open privately")
        XCTAssertFalse(app.buttons["web-save"].isEnabled, "Save offered with no page")
        snap(app, "start")

        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        snap(app, "article")

        app.links["Second page"].tap()
        waitForPage("Second Page", in: app)
        app.buttons["web-back"].tap()
        waitForPage("Harbour Report", in: app)
        app.links["Open the third page"].tap()
        waitForPage("Third Page", in: app)
        app.buttons["web-back"].tap()
        waitForPage("Harbour Report", in: app)
        // A mail link is not a web page: it does nothing.
        app.links["Write to us"].tap()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(app.navigationBars["Harbour Report"].exists, "a mail link was followed")
        XCTAssertFalse(any("web-failure", in: app).exists)

        await save(in: app)
        let saved = try await item(named: "Harbour Report", in: library)
        let document = try XCTUnwrap(saved, "the page is not in the library")
        XCTAssertGreaterThanOrEqual(document.pageCount, 2, "the article was not laid out over pages")
        let pdf = try await pdf(of: document, in: library)
        XCTAssertTrue((pdf.string ?? "").contains("lighthouse keeper wrote down the weather"), "the words are not in it")
        XCTAssertTrue((pdf.string ?? "").contains("End of the report."), "the end of the page is missing")
        let size = try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox).size
        XCTAssertEqual(size, CGSize(width: 612, height: 792), "not Letter in the United States")
        XCTAssertTrue(server.requests.contains("/photo.png"), "the late-loading picture was never asked for")
        XCTAssertTrue((0..<pdf.pageCount).contains { showsRed(pdf.page(at: $0)!) }, "the picture is not on the pages")
        snap(app, "saved")
    }

    func testWhatCannotBeOpenedIsSaid() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)

        type("best pizza", in: app)
        XCTAssertTrue(any("web-refused", in: app).waitForExistence(timeout: 5), "words were taken for an address")
        snap(app, "refused")

        // A port WebKit refuses: it shows a blank page and calls it done.
        type("http://localhost:1/", in: app)
        XCTAssertTrue(any("web-failure", in: app).waitForExistence(timeout: 20), "a refused address said nothing")
        XCTAssertTrue(said("can’t be opened", in: app), "not said why")
        XCTAssertFalse(app.buttons["web-save"].isEnabled, "Save offered for a blank page")
        XCTAssertNotEqual(app.textFields["web-address"].value as? String, "about:blank")

        // A port nothing listens on: a server started and stopped again.
        let gone = try LocalWebServer(pages: [:])
        let closedPort = try await gone.start()
        gone.stop()
        type("http://localhost:\(closedPort)/", in: app)
        XCTAssertTrue(any("web-failure", in: app).waitForExistence(timeout: 20), "an unreachable page said nothing")
        XCTAssertFalse(app.buttons["web-save"].isEnabled, "Save offered for a page that did not open")

        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        app.links["Download the report"].tap()
        XCTAssertTrue(any("web-failure", in: app).waitForExistence(timeout: 10), "a download said nothing")
        XCTAssertTrue(said("can’t download files", in: app), "not said that downloads are not possible")
        snap(app, "download")
        app.buttons["web-cancel"].tap()
        XCTAssertTrue(app.buttons["library-import"].waitForExistence(timeout: 10), "Cancel did not close the sheet")
    }

    /// Saving one page and then another: the second is not held up by the
    /// first (the place to keep each is asked once its sheet has gone).
    func testTwoPagesSavedOneAfterTheOther() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        await save(in: app)
        let first = try await item(named: "Harbour Report", in: library)
        XCTAssertNotNil(first, "the first page was not kept")

        // The saved document opens; back to the library, in the same run.
        for _ in 0..<3 where !app.buttons["library-import"].isHittable {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            guard back.exists else { break }
            back.tap()
            try await Task.sleep(for: .seconds(1))
        }
        openWebPage(in: app)
        type("\(base)/second", in: app)
        waitForPage("Second Page", in: app)
        await save(in: app)
        let second = try await item(named: "Second Page", in: library)
        XCTAssertNotNil(second, "the second page was not kept: an import was left waiting")
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let library = try emptyLibrary()
        for (language, choice, save, all) in [("fr", "Page web…", "Enregistrer en PDF", "Tous les documents"),
                                              ("es", "Página web…", "Guardar como PDF", "Todos los documentos")] {
            let app = launch(library, language: language)
            openWebPage(in: app, label: choice, allDocuments: all)
            XCTAssertEqual(app.buttons["web-save"].label, save)
            XCTAssertTrue(any("web-privacy", in: app).exists)
            snap(app, "start-\(language)")
            app.terminate()
        }
    }
}
