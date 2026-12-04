import PDFKit
import UIKit
import XCTest
import PaperTackCore
import PaperTackStore

/// Contents (owner, 2026-12-03, the GoodNotes quick wins): reached from the
/// title menu on iPhone and iPad as well as the Mac, it lists the file's own
/// table of contents and then the reader's bookmarks; Add This Page… keeps
/// the page on show under a name; both kinds of entry go to their page.
@MainActor final class ContentsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pt-contents-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// The pages as a PDF whose table of contents has Introduction on page 1
    /// and Results on page 3, written by Core Graphics' PDF context. Added with
    /// PDFKit and written with `dataRepresentation()`, the outline is dropped on
    /// iOS 27.0 (a probe had 2 entries before writing, none after re-reading;
    /// 2026-12-04), and Contents then had nothing of the file's own to list.
    private static func outlinedReport(_ pages: [String]) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for text in pages {
            context.beginPDFPage(nil)
            UIGraphicsPushContext(context)
            context.translateBy(x: 0, y: box.height)
            context.scaleBy(x: 1, y: -1)
            (text as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            UIGraphicsPopContext()
            context.endPDFPage()
        }
        let outline: [String: Any] = [kCGPDFOutlineChildren as String: [
            [kCGPDFOutlineTitle as String: "Introduction", kCGPDFOutlineDestination as String: 1],
            [kCGPDFOutlineTitle as String: "Results", kCGPDFOutlineDestination as String: 3],
        ]]
        CGPDFContextSetOutline(context, outline as CFDictionary)
        context.closePDF()
        return data as Data
    }

    /// A three-page PDF, with a table of contents when `outline` is set:
    /// Introduction on page 1, Results on page 3.
    private func openReport(outline: Bool, language: String = "en") async throws -> (XCUIApplication, LibraryStore, ItemID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-contents-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let words = ["Introduction to tides", "The middle of it", "Results and tables"]
        let data = outline ? try Self.outlinedReport(words) : SyntheticDocuments.textPDF(pages: words)
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Report.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: (0..<3).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Report", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 15))
        return (app, store, item.id)
    }

    private func waitForPage(_ app: XCUIApplication, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !(page.exists && page.label == label) { usleep(100_000) }
        XCTAssertEqual(page.exists ? page.label : "<absent>", label, file: file, line: line)
    }

    private func openContents(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Report")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "no title to open the menu from", file: file, line: line)
        title.tap()
        // By its words, as the title menu's items are found elsewhere.
        let item = app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@", "Contents", "document-contents")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Contents is not in the title menu", file: file, line: line)
        item.tap()
    }

    func testContentsListsTheFilesOwnAndYourPagesAndGoesToThem() async throws {
        let (app, store, item) = try await openReport(outline: true)
        defer { app.terminate() }
        let pages = try await store.pages(of: item)
        waitForPage(app, "Page 1 of 3")

        openContents(app)
        let introduction = app.buttons["outline-entry-0"]
        XCTAssertTrue(introduction.waitForExistence(timeout: 10), "the file's own contents are not listed")
        XCTAssertEqual(introduction.value as? String, "Introduction")
        XCTAssertEqual(app.buttons["outline-entry-1"].value as? String, "Results")
        XCTAssertFalse(app.buttons["contents-bookmark-0"].exists)

        // The page on show, kept under a name.
        app.buttons["contents-add-page"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Add This Page… asked for no name")
        field.typeText("Summary")
        app.alerts.buttons["OK"].firstMatch.tap()
        let summary = app.buttons["contents-bookmark-0"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "the page was not added")
        XCTAssertEqual(summary.label, "Summary")
        XCTAssertEqual(summary.value as? String, "Page 1")
        XCTAssertFalse(app.buttons["contents-add-page"].exists, "the page on show can be added twice")
        let saved = try await store.bookmarks(of: item)
        XCTAssertEqual(saved.map(\.name), ["Summary"])
        XCTAssertEqual(saved.map(\.pageID), [pages[0].id])
        snap(app, "contents")

        // The file's entry and the reader's both go to their page.
        app.buttons["outline-entry-1"].tap()
        waitForPage(app, "Page 3 of 3")
        openContents(app)
        XCTAssertTrue(app.buttons["contents-add-page"].waitForExistence(timeout: 5), "page 3 cannot be added")
        app.buttons["contents-bookmark-0"].tap()
        waitForPage(app, "Page 1 of 3")
    }

    /// A file with no contents of its own: says so, and offers to add the page.
    func testAFileWithoutContentsOffersToAddThePage() async throws {
        let (app, store, item) = try await openReport(outline: false)
        defer { app.terminate() }
        openContents(app)
        let empty = app.descendants(matching: .any).matching(identifier: "outline-empty").firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "an empty Contents says nothing")
        let add = app.buttons["contents-add-page"]
        XCTAssertTrue(add.exists, "an empty Contents offers nothing to add")
        snap(app, "contents-empty")
        add.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].firstMatch.tap()
        let added = app.buttons["contents-bookmark-0"]
        XCTAssertTrue(added.waitForExistence(timeout: 5), "an unnamed page was not added")
        XCTAssertEqual(added.label, "Page 1", "an unnamed bookmark is not called by its page")
        let saved = try await store.bookmarks(of: item)
        XCTAssertEqual(saved.map(\.name), [""])
    }
}
