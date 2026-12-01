import CoreGraphics
import XCTest
import PaperNestCore
import PaperNestStore

/// Document Properties from the title menu: the document's pages and page
/// size, and its original PDF's title, author, version and security — and
/// the sheet in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class DocumentPropertiesUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-properties-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A two-page Letter PDF with a title, an author and keywords.
    private func describedPDF() throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let info: [CFString: Any] = [kCGPDFContextTitle: "Quarterly Review", kCGPDFContextAuthor: "Finance Team",
                                     kCGPDFContextKeywords: ["budget", "review"] as CFArray, kCGPDFContextCreator: "Pages"]
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func open(language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papernest-properties-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(try describedPDF(), kind: .pdf, originalFilename: "Quarterly.pdf")
        _ = try await store.createItem(kind: .document, name: "Quarterly", pages: (0..<2).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Quarterly", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "the document did not open")
        return app
    }

    private func openProperties(_ app: XCUIApplication, menu: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Quarterly")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "no title menu", file: file, line: line)
        title.tap()
        let entry = app.buttons[menu]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "\(menu) is not in the title menu", file: file, line: line)
        entry.tap()
    }

    /// A row of the sheet, scrolled to: a Form's rows exist only on screen.
    private func row(_ id: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        for _ in 0..<6 where !element.exists { app.swipeUp() }
        return element
    }

    func testThePropertiesOfADocumentAndItsPDF() async throws {
        let app = try await open()
        defer { app.terminate() }
        openProperties(app, menu: "Properties…")
        XCTAssertTrue(app.navigationBars["Document Properties"].waitForExistence(timeout: 10), "no Document Properties")
        XCTAssertTrue(row("properties-pages", in: app).label.contains("2"), "pages: \(row("properties-pages", in: app).label)")
        XCTAssertTrue(row("properties-page-size", in: app).label.contains("US Letter"), row("properties-page-size", in: app).label)
        snap(app, "properties")
        XCTAssertTrue(row("properties-file-0", in: app).label.contains("Quarterly.pdf"))
        XCTAssertTrue(row("properties-title-0", in: app).label.contains("Quarterly Review"), row("properties-title-0", in: app).label)
        XCTAssertTrue(row("properties-author-0", in: app).label.contains("Finance Team"))
        XCTAssertTrue(row("properties-keywords-0", in: app).label.contains("budget"))
        XCTAssertTrue(row("properties-creator-0", in: app).label.contains("Pages"))
        XCTAssertTrue(row("properties-version-0", in: app).label.contains("1."))
        XCTAssertTrue(row("properties-security-0", in: app).label.contains("None"))
        XCTAssertFalse(app.descendants(matching: .any)["properties-printing-0"].exists, "an unrestricted PDF lists no limits")
        snap(app, "properties-pdf")
        app.buttons["properties-done"].tap()
        XCTAssertTrue(app.navigationBars["Document Properties"].waitForNonExistence(timeout: 5))
    }

    func testTheSheetInFrenchAndSpanish() async throws {
        for (language, menu, title, author) in [("fr", "Propriétés…", "Propriétés du document", "Auteur"),
                                                ("es", "Propiedades…", "Propiedades del documento", "Autor")] {
            let app = try await open(language: language)
            openProperties(app, menu: menu)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "\(language): no \(title)")
            let authorRow = row("properties-author-0", in: app)
            XCTAssertTrue(authorRow.label.contains(author), "\(language): \(authorRow.label)")
            XCTAssertLessThanOrEqual(authorRow.frame.maxX, app.frame.maxX, "\(language): the row runs off the screen")
            snap(app, "properties-\(language)")
            app.terminate()
        }
    }
}
