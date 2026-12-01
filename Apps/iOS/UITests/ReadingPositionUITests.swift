import XCTest
import PaperNestCore
import PaperNestStore

/// A document, and a notebook, open again at the page they were left at —
/// across a relaunch of the app.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class ReadingPositionUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-reading-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func launch(_ directory: URL, opening name: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", name, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "\(name) did not open")
        return app
    }

    private func waitForPage(_ app: XCUIApplication, _ label: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !(page.exists && page.label == label) { usleep(100_000) }
        XCTAssertEqual(page.exists ? page.label : "<absent>", label, file: file, line: line)
    }

    private func goToPage(_ app: XCUIApplication, _ number: Int, of count: Int, title: String,
                          file: StaticString = #filePath, line: UInt = #line) {
        let titleButton = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(titleButton.waitForExistence(timeout: 5), "no title menu", file: file, line: line)
        titleButton.tap()
        let entry = app.buttons["Go to Page…"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "no Go to Page in the title menu", file: file, line: line)
        entry.tap()
        let alert = app.alerts["Go to Page…"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), file: file, line: line)
        alert.textFields.firstMatch.typeText("\(number)")
        alert.buttons["Go"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), file: file, line: line)
        waitForPage(app, "Page \(number) of \(count)", file: file, line: line)
    }

    private func waitForSaved(_ store: LibraryStore, _ item: ItemID, _ expected: PageID,
                              file: StaticString = #filePath, line: UInt = #line) async throws {
        var saved: PageID?
        for _ in 0..<40 {
            saved = try await store.readingPosition(of: item)
            if saved == expected { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("the library holds \(String(describing: saved)), not the page left at", file: file, line: line)
    }

    func testADocumentOpensAgainAtThePageLeft() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papernest-reading-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["Chapter one", "Chapter two", "Chapter three"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Book.pdf")
        let item = try await store.createItem(kind: .document, name: "Book", pages: (0..<3).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let pages = try await store.pages(of: item.id)

        var app = launch(directory, opening: "Book")
        waitForPage(app, "Page 1 of 3")
        goToPage(app, 3, of: 3, title: "Book")
        try await waitForSaved(store, item.id, pages[2].id)
        app.terminate()

        app = launch(directory, opening: "Book")
        defer { app.terminate() }
        waitForPage(app, "Page 3 of 3")
        XCTAssertTrue(app.images["document-page-image"].isHittable, "page 3 is not on screen")
        snap(app, "document-reopened")
    }

    func testANotebookOpensAgainAtThePageLeft() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papernest-reading-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Lectures", pages: (0..<3).map { _ in
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined))
        }, assets: [])
        let pages = try await store.pages(of: item.id)

        var app = launch(directory, opening: "Lectures")
        waitForPage(app, "Page 1 of 3")
        goToPage(app, 3, of: 3, title: "Lectures")
        try await waitForSaved(store, item.id, pages[2].id)
        app.terminate()

        app = launch(directory, opening: "Lectures")
        defer { app.terminate() }
        waitForPage(app, "Page 3 of 3")
        // A notebook scrolls through all its pages: the one left at is the
        // one in view, not merely the one chosen.
        let page = app.images["document-page-image"]
        XCTAssertTrue(page.isHittable, "page 3 is chosen but not scrolled to")
        XCTAssertTrue(app.windows.firstMatch.frame.intersects(page.frame))
        snap(app, "notebook-reopened")
    }
}
