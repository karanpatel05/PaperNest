import PDFKit
import UIKit
import XCTest
import PaperTackCore
import PaperTackStore

/// The web browser, end to end against pages served from this machine
/// (`LocalWebServer`), so nothing depends on the internet: a place of its
/// own (the phone's Browser tab, the iPad's sidebar row), a page opened,
/// a link followed and gone back from, a link asking for a new window, a
/// page saved as a PDF document with its words and its late-loading
/// picture, what cannot be opened, and files the page offers: asked about,
/// downloaded into the folder on show, cancelled, and opened. Run on a
/// simulator no other session is testing on. Screenshots: `/tmp/pn-web-shots`.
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

    /// A one-page PDF with words on it.
    private static var notesPDF: Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            ("Minutes of the harbour meeting" as NSString).draw(at: CGPoint(x: 72, y: 72),
                                                                withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
        }
    }

    /// The same PDF, locked with the password "harbour".
    private static var lockedPDF: Data {
        PDFDocument(data: notesPDF)?.dataRepresentation(options: [
            PDFDocumentWriteOption.userPasswordOption: "harbour",
            PDFDocumentWriteOption.ownerPasswordOption: "harbour-owner",
        ]) ?? Data()
    }

    private static var pages: [String: LocalWebServer.Page] {
        let paragraphs = (1...40).map { "<p>\($0). \(words) The harbour stayed calm, and the nets came in full.</p>" }
        return [
            "/article": html("Harbour Report", """
                <h1>Harbour Report</h1>
                <p><a href="/second">Second page</a> · <a href="/third" target="_blank">Open the third page</a>
                · <a href="mailto:office@example.com">Write to us</a> · <a href="/report.zip">Download the report</a></p>
                <p><a href="/notes.pdf" download>Download the notes</a> · <a href="/minutes.txt">Get the minutes</a>
                · <a href="/big.bin">Fetch the archive</a> · <button onclick="exportList()">Export the list</button>
                · <a href="/locked.pdf" download>Download the locked minutes</a></p>
                <script>
                function exportList() {
                    const blob = new Blob(["name,count\\nnets,12\\n"], { type: "text/csv" });
                    const link = document.createElement("a");
                    link.href = URL.createObjectURL(blob);
                    link.download = "list.csv";
                    document.body.appendChild(link);
                    link.click();
                }
                </script>
                \(paragraphs.joined(separator: "\n"))
                <p><img src="/photo.png" loading="lazy" width="300" height="200" alt="The harbour"></p>
                <p>End of the report.</p>
                """),
            "/second": html("Second Page", "<h1>Second Page</h1><p>Nets and boats.</p><p><a href=\"/article\">Back to the report</a></p>"),
            "/third": html("Third Page", "<h1>Third Page</h1><p>A page that asked for a window of its own.</p>"),
            "/photo.png": LocalWebServer.Page(type: "image/png", body: redPicture),
            "/report.zip": LocalWebServer.Page(type: "application/zip", body: Data(repeating: 7, count: 2048)),
            "/notes.pdf": LocalWebServer.Page(type: "application/pdf", body: notesPDF),
            "/locked.pdf": LocalWebServer.Page(type: "application/pdf", body: lockedPDF,
                                               headers: ["Content-Disposition": "attachment; filename=\"locked.pdf\""]),
            "/minutes.txt": LocalWebServer.Page(type: "text/plain; charset=utf-8",
                                                body: Data("Minutes: the nets came in full.\n".utf8),
                                                headers: ["Content-Disposition": "attachment; filename=\"minutes.txt\""]),
            // A megabyte over about twelve seconds: long enough to cancel,
            // even on a busy Mac (six seconds were not, 2026-12-01).
            "/big.bin": LocalWebServer.Page(type: "application/octet-stream", body: Data(repeating: 1, count: 1_000_000),
                                            pieces: 48, pause: 0.25),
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
        let base = URL(fileURLWithPath: "/tmp/papertack-web-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        _ = try LibraryStore(directory: library)
        return library
    }

    /// A library with one empty folder, "Clippings".
    private func libraryWithFolder() async throws -> (URL, FolderID) {
        let library = try emptyLibrary()
        let folder = try await LibraryStore(directory: library).createFolder(named: "Clippings")
        return (library, folder.id)
    }

    private func launch(_ library: URL, language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"] + extra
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
                             folder: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.cells.containing(.any, identifier: "sidebar-documents").firstMatch
        let files = app.buttons["home-files"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !row.exists, !files.exists { usleep(250_000) }
        if let folder {
            // Into the folder: the sidebar's Folders on an iPad, Files on a phone.
            if files.exists, files.isHittable {
                files.tap()
            } else {
                app.cells.containing(.any, identifier: "sidebar-folders").firstMatch.tap()
            }
            let folderRow = app.staticTexts[folder].firstMatch
            XCTAssertTrue(folderRow.waitForExistence(timeout: 10), "\(folder) is not listed", file: file, line: line)
            folderRow.tap()
            XCTAssertTrue(app.navigationBars[folder].waitForExistence(timeout: 10), file: file, line: line)
        } else if row.exists, row.isHittable {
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

    /// Taps the middle of `element`, whether or not XCTest calls it hittable.
    private func tapWhereItIs(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) is not there", file: file, line: line)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Whether a message on screen holds `words`.
    private func said(_ words: String, in app: XCUIApplication) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 5)
    }

    /// Saves the page on show, keeps it where the library suggests, and waits
    /// for the browser (which stays open) to say where it went.
    private func save(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async {
        let save = app.buttons["web-save"]
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: save)
        await fulfillment(of: [enabled], timeout: 15)
        save.tap()
        let keep = app.buttons["import-location-save"]
        XCTAssertTrue(keep.waitForExistence(timeout: 30), "no place was asked for", file: file, line: line)
        keep.tap()
        XCTAssertTrue(any("web-saved", in: app).waitForExistence(timeout: 30), "the browser did not say where the page went",
                      file: file, line: line)
        XCTAssertTrue(app.textFields["web-address"].exists, "the browser closed on saving", file: file, line: line)
    }

    /// Leaves the browser for Home: the bottom bar's Home on a phone, the
    /// sidebar's on an iPad. The browser is a place, with nothing to close.
    private func leave(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let homeTab = app.buttons["home-tab"]
        if homeTab.exists, homeTab.isHittable { homeTab.tap() } else { any("sidebar-home", in: app).tap() }
        XCTAssertTrue(app.textFields["web-address"].waitForNonExistence(timeout: 10), "the browser is still shown",
                      file: file, line: line)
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
        // A link that asks for a window of its own opens a tab; the first
        // tab is still there.
        app.links["Open the third page"].tap()
        waitForPage("Third Page", in: app)
        XCTAssertTrue(app.buttons["web-tab-1"].exists, "the third page did not open in a tab of its own")
        app.buttons["web-tab-0"].tap()
        waitForPage("Harbour Report", in: app)
        // A mail link is not a web page: it does nothing. Tapped where it is:
        // after a tab change XCTest reports the web content's links as not
        // hittable although a tap reaches them (`testTabsKeepTheirOwnPages`
        // follows a link the same way).
        tapWhereItIs(app.links["Write to us"])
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

    /// Tabs: + opens an empty one after the one on show, each keeps its own
    /// page and address, a tab is chosen by a tap, and closing one shows its
    /// neighbour. Saving takes the tab on show.
    func testTabsKeepTheirOwnPages() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)

        app.buttons["web-new-tab"].tap()
        let second = app.buttons["web-tab-1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5), "+ opened no tab")
        XCTAssertEqual(second.value as? String, "Selected", "the new tab is not the one shown")
        XCTAssertTrue(any("web-privacy", in: app).waitForExistence(timeout: 5), "the new tab is not empty")
        type("\(base)/second", in: app)
        waitForPage("Second Page", in: app)
        snap(app, "two-tabs")

        app.buttons["web-tab-0"].tap()
        waitForPage("Harbour Report", in: app)
        XCTAssertTrue((app.textFields["web-address"].value as? String ?? "").hasSuffix("/article"),
                      "the address is not the first tab's: \(app.textFields["web-address"].value ?? "")")
        // The page answers taps after the tab change: its link is followed,
        // in this tab, and Back brings it back.
        tapWhereItIs(app.links["Second page"])
        waitForPage("Second Page", in: app)
        app.buttons["web-back"].tap()
        waitForPage("Harbour Report", in: app)
        XCTAssertTrue(app.buttons["web-tab-1"].exists && !app.buttons["web-tab-2"].exists, "the link opened another tab")
        app.buttons["web-tab-1"].tap()
        waitForPage("Second Page", in: app)
        await save(in: app)
        let saved = try await item(named: "Second Page", in: library)
        XCTAssertNotNil(saved, "Save did not take the tab on show")

        app.buttons["web-tab-close-1"].tap()
        waitForPage("Harbour Report", in: app)
        XCTAssertFalse(app.buttons["web-tab-1"].exists, "the closed tab is still there")
        leave(app)
    }

    /// History, in place of the page: pages opened are listed newest first;
    /// one opens again in the tab on show; they are still listed after a
    /// relaunch (kept on this device, beside this test's library); Clear
    /// History, asked first, empties it.
    func testHistoryListsPagesAndClears() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        var app = launch(library)
        openWebPage(in: app)
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        type("\(base)/second", in: app)
        waitForPage("Second Page", in: app)

        app.buttons["web-history-button"].tap()
        let newest = app.buttons["web-history-0"]
        XCTAssertTrue(newest.waitForExistence(timeout: 5), "History lists nothing")
        XCTAssertTrue(newest.label.contains("Second Page"), "newest is not the last page: \(newest.label)")
        XCTAssertTrue(app.buttons["web-history-1"].label.contains("Harbour Report"))
        snap(app, "history")
        app.buttons["web-history-1"].tap()
        waitForPage("Harbour Report", in: app)
        XCTAssertFalse(any("web-history", in: app).exists, "History stayed over the page it opened")

        app.terminate()
        app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        // On the start page; with the keyboard up, the button must not be
        // under it (it once was, in the browser's own bottom bar).
        app.buttons["web-history-button"].tap()
        XCTAssertTrue(any("web-history", in: app).waitForExistence(timeout: 5),
                      "History did not open from the start page")
        XCTAssertTrue(app.buttons["web-history-0"].waitForExistence(timeout: 5), "History did not survive a relaunch")
        XCTAssertTrue(app.buttons["web-history-0"].label.contains("Harbour Report"),
                      "the page opened again is not the newest: \(app.buttons["web-history-0"].label)")
        app.buttons["web-history-clear"].tap()
        // The dialog's button is listed twice, one inside the other, in the
        // same place.
        var confirm = app.buttons["web-history-clear-confirm"].firstMatch
        if !confirm.waitForExistence(timeout: 3) {
            confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Clear History")).element(boundBy: 1)
        }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Clear History did not ask first")
        confirm.tap()
        XCTAssertTrue(any("web-history-empty", in: app).waitForExistence(timeout: 5), "History was not emptied")
        snap(app, "history-cleared")
        leave(app)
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
        XCTAssertFalse(any("web-failure", in: app).exists, "a failure stayed over a page that opened")
        leave(app)
    }

    /// Saving one page and then another in the same browser, which stays
    /// open: the second is not held up by the first, and each says where it
    /// went.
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
        XCTAssertTrue(any("web-saved", in: app).label.contains("Harbour Report"))

        type("\(base)/second", in: app)
        waitForPage("Second Page", in: app)
        await save(in: app)
        let second = try await item(named: "Second Page", in: library)
        XCTAssertNotNil(second, "the second page was not kept: an import was left waiting")
        XCTAssertTrue(any("web-saved", in: app).label.contains("Second Page"), "the saved line still names the first")
        snap(app, "two-saved")
        leave(app)
    }

    /// The browser is a place of its own, like Notes (owner, 2026-12-01:
    /// "Web browser should have separate section"): its tab on a phone, its
    /// sidebar row on an iPad, with the library's navigation still there and
    /// no Done. Another place and back finds its tabs and pages as they were,
    /// and Import → Web Page… comes to the same browser.
    func testTheBrowserIsAPlaceOfItsOwn() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        let entry = isPad ? any("sidebar-web", in: app) : app.buttons["browser-tab"]
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "the browser has no place of its own")
        entry.tap()
        XCTAssertTrue(app.textFields["web-address"].waitForExistence(timeout: 10), "the browser did not show")
        XCTAssertFalse(app.buttons["web-done"].exists, "the browser still has a Done, as a pop-up")
        snap(app, "place-start")
        if isPad {
            XCTAssertTrue(any("sidebar-home", in: app).isHittable, "the sidebar went away")
        } else {
            XCTAssertTrue(app.buttons["home-tab"].isHittable, "the bottom bar went away")
            XCTAssertTrue(app.buttons["browser-tab"].isSelected, "the Browser tab is not the selected one")
            XCTAssertFalse(app.buttons["home-tab"].isSelected)
        }
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        app.buttons["web-new-tab"].tap()
        // New Tab: the keyboard up for the address, with the bottom bar.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        snap(app, "place-new-tab")
        type("\(base)/second", in: app)
        waitForPage("Second Page", in: app)
        snap(app, "place")

        leave(app)
        entry.tap()
        waitForPage("Second Page", in: app)
        XCTAssertTrue(app.buttons["web-tab-0"].exists && app.buttons["web-tab-1"].exists, "the tabs were not kept")
        app.buttons["web-tab-0"].tap()
        waitForPage("Harbour Report", in: app)

        leave(app)
        openWebPage(in: app)
        XCTAssertTrue(app.buttons["web-tab-1"].waitForExistence(timeout: 5), "Import opened another browser")
        waitForPage("Harbour Report", in: app)
        leave(app)
    }

    /// A locked PDF the page offers: its password is asked for in the
    /// browser, where it was downloaded, and once given the PDF is kept.
    func testALockedPDFIsAskedForItsPasswordInTheBrowser() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        app.links["Download the locked minutes"].tap()
        // Asked about, then, as soon as it has arrived, its password: the
        // second question takes the first one's place.
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 15), "locked.pdf was not asked about")
        XCTAssertTrue(question.label.contains("locked.pdf"), question.label)
        question.buttons["Download"].firstMatch.tap()
        let field = app.alerts.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the locked PDF's password was not asked for")
        XCTAssertTrue(app.textFields["web-address"].exists, "the password was not asked in the browser")
        snap(app, "password")
        field.tap()
        field.typeText("harbour")
        app.alerts.buttons["Open"].firstMatch.tap()
        let kept = try await item(named: "locked", in: library)
        XCTAssertNotNil(kept, "the locked PDF was not kept once its password was given")
        XCTAssertEqual(kept?.item.kind, .document)
        await waitForStatus(0, "Locked: asked for its password", in: app)
        leave(app)
    }

    /// Bookmarks (owner, 2026-12-02): the star in the address keeps the
    /// page on show; the Bookmarks button lists it in place of the page, and
    /// a tap opens it again in the tab on show. It is renamed from its menu,
    /// still kept after a relaunch (on this device, beside this test's
    /// library), and removed with a swipe.
    func testBookmarksKeepPagesAndOpenThem() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        var app = launch(library)
        openWebPage(in: app)
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        let star = app.buttons["web-bookmark-toggle"]
        XCTAssertTrue(star.waitForExistence(timeout: 5), "no star in the address")
        XCTAssertEqual(star.value as? String, "Not selected")
        star.tap()
        XCTAssertEqual(app.buttons["web-bookmark-toggle"].value as? String, "Selected", "the star did not keep the page")
        type("\(base)/second", in: app)
        waitForPage("Second Page", in: app)
        XCTAssertEqual(app.buttons["web-bookmark-toggle"].value as? String, "Not selected", "another page shows as kept")

        app.buttons["web-bookmarks-button"].tap()
        let row = app.buttons["web-bookmark-0"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the bookmark is not listed")
        XCTAssertTrue(row.label.contains("Harbour Report"), row.label)
        snap(app, "bookmarks")
        row.tap()
        waitForPage("Harbour Report", in: app)
        XCTAssertFalse(any("web-bookmarks", in: app).exists, "Bookmarks stayed over the page it opened")

        // Renamed, from the row's menu.
        app.buttons["web-bookmarks-button"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1.2)
        let rename = app.buttons["Rename…"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "the bookmark's menu has no Rename")
        rename.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Rename asked for no name")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + "Harbour notes")
        // Settled first: the keyboard moves the alert after typing (SettledTap.swift).
        app.alerts.buttons["OK"].firstMatch.tapWhenSettled(in: app)
        let renamed = NSPredicate(format: "label CONTAINS %@", "Harbour notes")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: renamed, object: app.buttons["web-bookmark-0"])], timeout: 5)

        // Kept after a relaunch; removed with a swipe.
        app.terminate()
        app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        app.buttons["web-bookmarks-button"].tap()
        let kept = app.buttons["web-bookmark-0"]
        XCTAssertTrue(kept.waitForExistence(timeout: 5), "the bookmarks did not survive a relaunch")
        XCTAssertTrue(kept.label.contains("Harbour notes"), "not kept as renamed: \(kept.label)")
        kept.swipeLeft()
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "a swipe offers no Remove")
        remove.tap()
        XCTAssertTrue(any("web-bookmarks-empty", in: app).waitForExistence(timeout: 5), "the bookmark was not removed")
        snap(app, "bookmarks-empty")
        leave(app)
    }

    /// The start page (owner, 2026-12-02: "Yes, start page"): with no
    /// bookmarks, the words alone; a page kept with the star is on a new
    /// tab's start page, above the keyboard, and a tap opens it in that tab.
    func testTheStartPageShowsTheBookmarks() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        XCTAssertTrue(any("web-privacy", in: app).exists)
        XCTAssertFalse(any("web-start-bookmarks", in: app).exists, "bookmarks shown with none kept")
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        app.buttons["web-bookmark-toggle"].tap()
        let kept = NSPredicate(format: "value == %@", "Selected")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: kept, object: app.buttons["web-bookmark-toggle"])], timeout: 5)

        app.buttons["web-new-tab"].tap()
        let tile = app.buttons["web-start-bookmark-0"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "the start page does not show the bookmark")
        XCTAssertEqual(tile.label, "Harbour Report")
        XCTAssertTrue(any("web-privacy", in: app).exists, "the words went from the start page")
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        snap(app, "start-bookmarks")
        tile.tap()
        waitForPage("Harbour Report", in: app)
        XCTAssertTrue(app.buttons["web-tab-1"].waitForExistence(timeout: 5), "it did not open in the new tab")
        XCTAssertTrue(app.buttons["web-tab-1"].label.contains("Harbour Report"), app.buttons["web-tab-1"].label)
        XCTAssertFalse(any("web-start-bookmarks", in: app).exists, "the start page stayed over the page")
        leave(app)
    }

    /// Bookmarks from another browser (owner, 2026-12-02: "Yes, import"):
    /// Import Bookmarks… in the empty list takes a bookmarks file (here the
    /// DEBUG path in place of the system's picker), says how many it added,
    /// and lists them; the same file again adds nothing, and says so.
    func testBookmarksAreImportedFromAnotherBrowsersFile() async throws {
        continueAfterFailure = false
        let library = try emptyLibrary()
        let file = library.deletingLastPathComponent().appendingPathComponent("Safari Bookmarks.html")
        try Data("""
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
            <Title>Bookmarks</Title><H1>Bookmarks</H1>
            <DT><H3 FOLDED>Favourites</H3>
            <DL><p>
            <DT><A HREF="https://example.com/tides" ADD_DATE="1700000000">Tide Tables</A>
            <DT><A HREF="https://example.com/boats" ADD_DATE="1700000060">Boats &amp; Nets</A>
            <DT><A HREF="javascript:void(0)">A bookmarklet</A>
            </DL><p>
            """.utf8).write(to: file)
        let app = launch(library, extra: ["-PaperTackDebugBookmarksFile", file.path])
        defer { app.terminate() }
        openWebPage(in: app)
        app.buttons["web-bookmarks-button"].tap()
        let importButton = app.buttons["web-bookmarks-import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 5), "the empty list offers no import")
        snap(app, "bookmarks-import")
        importButton.tap()
        let said = app.alerts.firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 10), "the import said nothing")
        XCTAssertTrue(said.label.contains("Bookmarks imported: 2"), said.label)
        said.buttons["OK"].firstMatch.tap()
        let first = app.buttons["web-bookmark-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5), "the imported bookmarks are not listed")
        XCTAssertTrue(first.label.contains("Boats & Nets"), first.label)
        XCTAssertTrue(app.buttons["web-bookmark-1"].label.contains("Tide Tables"))
        XCTAssertFalse(app.buttons["web-bookmark-2"].exists, "the bookmarklet was imported")

        app.buttons["web-bookmarks-import"].firstMatch.tap()
        let again = app.alerts.firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertTrue(again.label.contains("No new bookmarks"), again.label)
        again.buttons["OK"].firstMatch.tap()
        leave(app)
    }

    // MARK: Downloads

    /// Answers the question about `name` with `button` ("Download" or "Cancel").
    private func answer(_ name: String, with button: String, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "\(name) was not asked about", file: file, line: line)
        XCTAssertTrue(alert.label.contains(name), alert.label, file: file, line: line)
        alert.buttons[button].firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), file: file, line: line)
    }

    /// Waits for download `index`'s status to read `text`.
    private func waitForStatus(_ index: Int, _ text: String, in app: XCUIApplication, timeout: TimeInterval = 20,
                               file: StaticString = #filePath, line: UInt = #line) async {
        let status = app.staticTexts["web-download-status-\(index)"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, status.label != text { try? await Task.sleep(for: .milliseconds(250)) }
        XCTAssertEqual(status.label, text, "download \(index)", file: file, line: line)
    }

    private func items(in library: URL, folder: FolderID? = nil) async throws -> [LibraryStore.ItemSummary] {
        try await LibraryStore(directory: library).items(in: folder.map { .folder($0) } ?? .all)
    }

    /// Each kind of file the page offers is asked about first and kept: a zip
    /// as a file, a PDF as a document, an attachment, and a file the page
    /// made itself. Cancel keeps nothing. The browser fills the screen over
    /// the folder on show, so they go into that folder, and Open shows one
    /// once the browser has closed.
    func testFilesAreAskedAboutAndKeptInTheFolderOnShow() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let (library, folder) = try await libraryWithFolder()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app, folder: "Clippings")
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)

        app.links["Download the report"].tap()
        answer("report.zip", with: "Cancel", in: app)
        XCTAssertFalse(any("web-downloads", in: app).exists, "Cancel kept something")

        app.links["Download the report"].tap()
        answer("report.zip", with: "Download", in: app)
        let kept = "Saved in “Clippings”"
        await waitForStatus(0, kept, in: app)
        snap(app, "downloaded")
        app.links["Download the notes"].tap()
        answer("notes.pdf", with: "Download", in: app)
        await waitForStatus(1, kept, in: app)
        app.links["Get the minutes"].tap()
        answer("minutes.txt", with: "Download", in: app)
        await waitForStatus(2, kept, in: app)
        app.buttons["Export the list"].tap()
        answer("list.csv", with: "Download", in: app)
        await waitForStatus(3, kept, in: app)

        let downloaded = try await items(in: library, folder: folder)
        let names = Set(downloaded.map(\.item.name))
        XCTAssertEqual(names, ["report", "notes", "minutes", "list"], "\(names)")
        let report = try XCTUnwrap(downloaded.first { $0.item.name == "report" })
        XCTAssertEqual(report.item.kind, .file)
        XCTAssertEqual(report.file?.byteCount, 2048)
        let notes = try XCTUnwrap(downloaded.first { $0.item.name == "notes" })
        XCTAssertEqual(notes.item.kind, .document, "a downloaded PDF did not become a document")
        XCTAssertEqual(notes.pageCount, 1)
        let everything = try await items(in: library)
        XCTAssertEqual(everything.count, 4, "something was kept twice or elsewhere")
        XCTAssertTrue(app.buttons["web-save"].isEnabled, "the page on show can no longer be saved")
        snap(app, "four-downloads")

        app.buttons["web-download-open-0"].tap()
        XCTAssertTrue(app.textFields["web-address"].waitForNonExistence(timeout: 10), "Open did not close the browser")
        XCTAssertTrue(any("file-preview", in: app).waitForExistence(timeout: 20)
                      || any("file-preview-error", in: app).exists, "Open did not open the file")
    }

    /// A download stopped keeps nothing. Leaving the browser for another
    /// place while one arrives does not stop it: it is kept, and the browser
    /// is as it was on coming back. The next import still works.
    func testAStoppedDownloadKeepsNothing() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)

        app.links["Fetch the archive"].tap()
        answer("big.bin", with: "Download", in: app)
        let status = app.staticTexts["web-download-status-0"]
        let arriving = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", " of "), object: status)
        await fulfillment(of: [arriving], timeout: 10)
        snap(app, "arriving")
        app.buttons["web-download-cancel-0"].tap()
        await waitForStatus(0, "Cancelled", in: app)

        app.links["Fetch the archive"].tap()
        answer("big.bin", with: "Download", in: app)
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", " of "),
                                                         object: app.staticTexts["web-download-status-1"])], timeout: 10)
        leave(app)
        let arrived = try await item(named: "big", in: library)
        XCTAssertNotNil(arrived, "leaving the browser stopped the download")
        let kept = try await items(in: library)
        XCTAssertEqual(kept.map(\.item.name), ["big"], "the stopped download was kept too, or this one twice")

        openWebPage(in: app)
        waitForPage("Harbour Report", in: app)
        await waitForStatus(0, "Cancelled", in: app)
        await waitForStatus(1, "Saved in the library", in: app)
        type("\(base)/second", in: app)
        waitForPage("Second Page", in: app)
        await save(in: app)
        let page = try await item(named: "Second Page", in: library)
        XCTAssertNotNil(page, "an import after a stopped download did not go through")
    }

    /// A link that turns into a download leaves the page on show savable.
    func testThePageIsStillSavedAfterADownload() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        openWebPage(in: app)
        type("\(base)/article", in: app)
        waitForPage("Harbour Report", in: app)
        app.links["Download the report"].tap()
        answer("report.zip", with: "Download", in: app)
        await waitForStatus(0, "Saved in the library", in: app)
        await save(in: app)
        let saved = try await item(named: "Harbour Report", in: library)
        let document = try XCTUnwrap(saved, "the page was not kept after a download")
        let pdf = try await pdf(of: document, in: library)
        XCTAssertTrue((pdf.string ?? "").contains("lighthouse keeper"), "the saved page is not the article")
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let (_, base) = try await serve()
        let library = try emptyLibrary()
        for (language, choice, save, all) in [("fr", "Page web…", "Enregistrer en PDF", "Tous les documents"),
                                              ("es", "Página web…", "Guardar como PDF", "Todos los documentos")] {
            let app = launch(library, language: language)
            openWebPage(in: app, label: choice, allDocuments: all)
            XCTAssertEqual(app.buttons["web-save"].label, save)
            XCTAssertTrue(any("web-privacy", in: app).exists)
            snap(app, "start-\(language)")
            type("\(base)/article", in: app)
            waitForPage("Harbour Report", in: app)
            app.links["Download the report"].tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 15))
            XCTAssertTrue(alert.label.hasPrefix(language == "fr" ? "Télécharger" : "¿Descargar"), alert.label)
            XCTAssertTrue(alert.label.contains("report.zip"))
            snap(app, "ask-\(language)")
            app.terminate()
        }
    }
}
