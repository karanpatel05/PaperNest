import XCTest
import PaperTackCore
import PaperTackStore

/// Links on marks, end to end: the lasso selects ink, ⋯ → Add Link… links it
/// to a page of this notebook, another notebook's page or a web address, and
/// a tap on the badge follows it — with the pen in hand too, without drawing.
/// Each test makes its own library, so none needs the seeded ones.
/// Screenshots: `/tmp/pn-marklink-shots`.
@MainActor final class MarkLinkUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private struct Seeded {
        let directory: URL
        let store: LibraryStore
        let pages: [PageID]
        let other: [PageID]
    }

    /// "Journal" with three pages, two strokes on the first; "Reading" with two.
    private func seed() async throws -> Seeded {
        let directory = URL(fileURLWithPath: "/tmp/papertack-marklink-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let blank = LibraryStore.NewPage(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))
        let reading = try await store.createItem(kind: .notebook, name: "Reading", pages: [blank, blank], assets: [])
        let journal = try await store.createItem(kind: .notebook, name: "Journal", pages: [blank, blank, blank], assets: [])
        let pages = try await store.pages(of: journal.id).map(\.id)
        for (index, y) in [260.0, 320.0].enumerated() {
            try await store.saveObject(PageObject(pageID: pages[0], zKey: "K\(index)", payload: .ink(InkStroke(
                tool: .pen, color: .black, width: 4,
                points: stride(from: 160.0, through: 420.0, by: 20).map { InkPoint(x: $0, y: y + ($0.truncatingRemainder(dividingBy: 40) == 0 ? 0 : 12)) })),
                modifiedAt: Date(timeIntervalSince1970: 1_700_000_000)))
        }
        return Seeded(directory: directory, store: store, pages: pages, other: try await store.pages(of: reading.id).map(\.id))
    }

    private func launch(_ directory: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Journal", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-marklink-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func press(_ element: XCUIElement) {
        if element.isHittable { element.tap() } else { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    /// Lasso → Select All → ⋯ → `item`.
    private func selectAllAndChoose(_ app: XCUIApplication, _ item: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let lasso = app.buttons["studio-tool-lasso"]
        XCTAssertTrue(lasso.waitForExistence(timeout: 30), "the notebook did not open", file: file, line: line)
        lasso.tap()
        let selectAll = app.buttons["studio-lasso-select-all"]
        if !selectAll.waitForExistence(timeout: 5) { lasso.tap() }
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5), "the Lasso's panel did not open", file: file, line: line)
        let panel = app.scrollViews.containing(NSPredicate(format: "identifier == %@", "studio-lasso-select-all")).firstMatch
        for _ in 0..<6 where !selectAll.isHittable && panel.exists { panel.swipeUp(velocity: .slow) }
        press(selectAll)
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "no selection bar", file: file, line: line)
        press(more)
        let entry = app.buttons[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "\(item) is not in the selection menu", file: file, line: line)
        entry.tap()
    }

    /// Lets go of what the lasso holds; its links' badges stand down until then.
    private func letGo(_ app: XCUIApplication) {
        let clear = app.buttons["selection-clear"]
        if clear.waitForExistence(timeout: 2) { clear.tap() }
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5), "the selection was not let go")
    }

    private func objects(_ store: LibraryStore, _ page: PageID,
                         until condition: ([PageObject]) -> Bool) async throws -> [PageObject] {
        var objects = try await store.objects(on: page)
        for _ in 0..<100 where !condition(objects) {
            try await Task.sleep(for: .milliseconds(100))
            objects = try await store.objects(on: page)
        }
        return objects
    }

    private func waitForPage(_ app: XCUIApplication, _ label: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !(page.exists && page.label == label) { usleep(100_000) }
        XCTAssertEqual(page.exists ? page.label : "<absent>", label, file: file, line: line)
    }

    /// Ink linked to page 3 of the same notebook. The badge says where it
    /// goes, and a tap on it with the pen in hand turns to page 3 and draws
    /// nothing.
    func testLinkInkToAPageAndFollowItWithThePenInHand() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory)
        defer { app.terminate() }

        selectAllAndChoose(app, "Add Link…")
        let page3 = app.buttons["marklink-page-3"]
        XCTAssertTrue(page3.waitForExistence(timeout: 10), "the link sheet did not open on this notebook's pages")
        XCTAssertEqual(app.buttons["marklink-kind-page"].value as? String, "Selected", "a page is not the first choice")
        XCTAssertFalse(app.buttons["marklink-save"].isEnabled, "Link offered before a page was chosen")
        snap(app, "sheet-page")
        page3.tap()
        XCTAssertEqual(page3.value as? String, "Selected")
        app.buttons["marklink-save"].tap()
        XCTAssertTrue(page3.waitForNonExistence(timeout: 10), "the sheet stayed open")

        let linked = try await objects(seeded.store, seeded.pages[0]) { $0.allSatisfy { $0.link != nil } }
        XCTAssertEqual(linked.count, 2)
        XCTAssertTrue(linked.allSatisfy { $0.link?.target == .page(seeded.pages[2]) }, "not linked to page 3")
        XCTAssertEqual(Set(linked.compactMap { $0.link?.group }).count, 1, "one link for the whole selection")

        // While the lasso still holds the ink its badge stands down: the
        // selection bar is where it would be.
        let badge = app.buttons["mark-link"]
        XCTAssertFalse(badge.exists, "a badge over the selection bar")
        letGo(app)
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "no badge on the linked ink")
        XCTAssertEqual(app.buttons.matching(identifier: "mark-link").count, 1, "one badge for the selection")
        XCTAssertEqual(badge.label, "Go to page 3")
        snap(app, "badge")

        // The pen in hand: the badge still takes the tap.
        let pen = app.buttons["studio-tool-pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 5))
        pen.tap()
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "the badge went when the pen was taken up")
        badge.tap()
        waitForPage(app, "Page 3 of 3")
        let after = try await seeded.store.objects(on: seeded.pages[0])
        XCTAssertEqual(after, linked, "the tap drew or changed something")
        let onPage3 = try await seeded.store.objects(on: seeded.pages[2])
        XCTAssertTrue(onPage3.isEmpty, "the tap drew on page 3")
    }

    /// A web address: one PaperTack will not open is refused in the sheet;
    /// a good one is asked about, with its whole address, before it opens.
    /// Remove Link takes it away and Undo puts it back.
    func testAWebLinkIsAskedAboutFirstAndCanBeRemoved() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory)
        defer { app.terminate() }

        selectAllAndChoose(app, "Add Link…")
        let web = app.buttons["marklink-kind-web"]
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        web.tap()
        let field = app.textFields["marklink-address"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("javascript:alert(1)")
        XCTAssertTrue(app.staticTexts["marklink-address-invalid"].waitForExistence(timeout: 5), "no word on a bad address")
        XCTAssertFalse(app.buttons["marklink-save"].isEnabled, "a script was accepted as an address")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 19))
        field.typeText("example.com/notes")
        XCTAssertTrue(app.buttons["marklink-save"].isEnabled)
        snap(app, "sheet-web")
        app.buttons["marklink-save"].tap()

        let linked = try await objects(seeded.store, seeded.pages[0]) { $0.allSatisfy { $0.link != nil } }
        XCTAssertTrue(linked.allSatisfy { $0.link?.target == .url(URL(string: "https://example.com/notes")!) })

        let badge = app.buttons["mark-link"]
        letGo(app)
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertEqual(badge.label, "Link: https://example.com/notes")
        badge.tap()
        let alert = app.alerts["Open this link?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the address opened without asking")
        XCTAssertTrue(alert.staticTexts["https://example.com/notes"].exists, "the whole address is not shown")
        snap(app, "ask")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))

        selectAllAndChoose(app, "Remove Link")
        let removed = try await objects(seeded.store, seeded.pages[0]) { $0.allSatisfy { $0.link == nil } }
        XCTAssertTrue(removed.allSatisfy { $0.link == nil }, "Remove Link left a link")
        letGo(app)
        XCTAssertTrue(badge.waitForNonExistence(timeout: 5), "the badge stayed")
        app.buttons["notebook-undo"].tap()
        let back = try await objects(seeded.store, seeded.pages[0]) { $0 == linked }
        XCTAssertEqual(back, linked, "Undo did not put the link back")
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "the badge did not come back with the link")
    }

    /// Ink linked to page 2 of another notebook: a tap on the badge opens
    /// that notebook at that page.
    func testALinkIntoAnotherNotebookOpensItAtThePage() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory)
        defer { app.terminate() }

        selectAllAndChoose(app, "Add Link…")
        let document = app.buttons["marklink-document"]
        XCTAssertTrue(document.waitForExistence(timeout: 10))
        XCTAssertEqual(document.value as? String, "Journal")
        document.tap()
        let reading = app.buttons.matching(identifier: "marklink-document-row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Reading")).firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 5), "Reading is not offered")
        snap(app, "sheet-documents")
        reading.tap()
        let page2 = app.buttons["marklink-page-2"]
        XCTAssertTrue(page2.waitForExistence(timeout: 5))
        XCTAssertEqual(document.value as? String, "Reading")
        XCTAssertFalse(app.buttons["marklink-page-3"].exists, "still Journal's pages")
        page2.tap()
        app.buttons["marklink-save"].tap()

        let linked = try await objects(seeded.store, seeded.pages[0]) { $0.allSatisfy { $0.link != nil } }
        XCTAssertTrue(linked.allSatisfy { $0.link?.target == .page(seeded.other[1]) })
        let badge = app.buttons["mark-link"]
        letGo(app)
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertEqual(badge.label, "Go to page 2 of “Reading”")
        badge.tap()
        waitForPage(app, "Page 2 of 2")
        snap(app, "followed-into-reading")
    }
}
