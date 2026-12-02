import XCTest
import PaperTackCore
import PaperTackStore

/// Adding a page of the new papers from the Insert tool: the page is the
/// paper chosen, a meeting page arrives with its headings in the reader's
/// language, every paper is offered, and a monthly calendar and a daily
/// planner arrive with theirs. Checked by reading the library back
/// from disk.
///
/// No `continueAfterFailure = false` and no `async` `tearDown`: after a
/// failure either left the runner idle in tear-down.
@MainActor final class StationeryUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func open(language: String, region: String? = nil) async throws -> (XCUIApplication, LibraryStore, ItemID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-stationery-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Stationery", pages: [
            .init(sourceSize: LibraryStore.notebookPageSize, content: .template(.lined))
        ], assets: [])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Stationery", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", region ?? (language == "en" ? "en_US" : language)]
        app.launch()
        XCTAssertTrue(app.buttons["studio-tool-lasso"].waitForExistence(timeout: 30))
        return (app, store, item.id)
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-stationery-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A tool on the main toolbar, scrolled into reach on a phone.
    private func tool(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no \(identifier)")
        let bar = app.scrollViews["notebook-tool-bar"]
        let reach = bar.frame.intersection(app.windows.firstMatch.frame).insetBy(dx: 10, dy: 0)
        for _ in 0..<8 where button.frame.midX > reach.maxX { bar.swipeLeft() }
        for _ in 0..<8 where button.frame.midX < reach.minX { bar.swipeRight() }
        return button
    }

    /// A card in the sideways row, brought fully into view by short, slow
    /// drags towards it: a swipe flings the row past the card.
    private func bringIntoView(_ card: XCUIElement, in row: XCUIElement) {
        for _ in 0..<12 {
            let visible = row.frame
            // In view first: asking whether a card far along the row can be
            // tapped fails outright on the iPad ("activation point invalid").
            if card.frame.minX >= visible.minX - 1 && card.frame.maxX <= visible.maxX + 1 && card.isHittable { return }
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let towards: CGFloat = card.frame.midX > visible.midX ? -110 : 110
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: towards, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.15)
        }
    }

    private func headings(_ store: LibraryStore, _ page: PageID) async throws -> [String] {
        try await store.objects(on: page).compactMap { if case .text(let box) = $0.payload { box.text } else { nil } }
    }

    private func addMeetingPage(language: String, title: String) async throws {
        let (app, store, item) = try await open(language: language)
        defer { app.terminate() }
        tool("studio-tool-insert", in: app).tap()
        let meeting = app.buttons["insert-page-meeting"]
        XCTAssertTrue(meeting.waitForExistence(timeout: 10), "the Insert panel did not open")
        snap(app, "insert-\(language)")
        // Every paper is offered, in a row that scrolls sideways.
        let row = app.scrollViews["insert-page-papers"]
        for paper in PageTemplate.pickerOrder.map(\.rawValue) {
            let card = app.buttons["insert-page-\(paper)"]
            bringIntoView(card, in: row)
            XCTAssertTrue(row.frame.insetBy(dx: -1, dy: -1).contains(card.frame) && card.isHittable, "\(language): the \(paper) paper cannot be reached")
        }
        bringIntoView(meeting, in: row)
        // The panel's other tools are still in view beside the papers.
        XCTAssertTrue(app.buttons["insert-date-time"].exists, "\(language): the papers pushed the other tools out")
        meeting.tap()

        var pages: [Page] = []
        for _ in 0..<40 {
            pages = try await store.pages(of: item)
            if pages.count == 2 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertEqual(pages.count, 2, "\(language): no page was added")
        guard let added = pages.last else { return }
        XCTAssertEqual(added.content, .template(.meeting))
        let written = try await headings(store, added.id)
        XCTAssertEqual(written.count, 5, "\(language): \(written)")
        XCTAssertEqual(written.first, title, "\(language): the title heading is not in the reader's language")
        let firstPage = try await headings(store, pages[0].id)
        XCTAssertTrue(firstPage.isEmpty, "the lined page gained headings")
        try await Task.sleep(for: .milliseconds(600))
        snap(app, "meeting-page-\(language)")
    }

    func testAMeetingPageArrivesWithItsHeadings() async throws {
        try await addMeetingPage(language: "en", title: "Meeting")
    }

    /// A French reader in the US, the usual way a language is set: the
    /// language changed, the region kept. The days are French, and the week
    /// starts on Sunday.
    func testAPlannerPageForAFrenchReaderInTheUS() async throws {
        let (app, store, item) = try await open(language: "fr", region: "en_US")
        defer { app.terminate() }
        tool("studio-tool-insert", in: app).tap()
        let row = app.scrollViews["insert-page-papers"]
        let planner = app.buttons["insert-page-planner"]
        XCTAssertTrue(planner.waitForExistence(timeout: 10), "the Insert panel did not open")
        bringIntoView(planner, in: row)
        planner.tap()
        var pages: [Page] = []
        for _ in 0..<40 {
            pages = try await store.pages(of: item)
            if pages.count == 2 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        guard pages.count == 2, let added = pages.last else { return XCTFail("no page was added") }
        XCTAssertEqual(added.content, .template(.planner))
        let written = try await headings(store, added.id)
        XCTAssertEqual(Array(written.prefix(3)), ["Semaine du", "Dimanche", "Lundi"], "\(written)")
        XCTAssertEqual(written.count, 9)
        try await Task.sleep(for: .milliseconds(600))
        snap(app, "planner-page-fr-US")
    }

    /// A page of one of the papers of 2026-12-01 from the Insert panel's
    /// row, and the headings it arrives with.
    private func addPage(_ paper: PageTemplate, language: String, region: String) async throws -> [String] {
        let (app, store, item) = try await open(language: language, region: region)
        defer { app.terminate() }
        tool("studio-tool-insert", in: app).tap()
        let row = app.scrollViews["insert-page-papers"]
        let card = app.buttons["insert-page-\(paper.rawValue)"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the Insert panel did not open")
        bringIntoView(card, in: row)
        card.tap()
        var pages: [Page] = []
        for _ in 0..<40 {
            pages = try await store.pages(of: item)
            if pages.count == 2 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        guard pages.count == 2, let added = pages.last else {
            XCTFail("\(paper): no page was added")
            return []
        }
        XCTAssertEqual(added.content, .template(paper))
        try await Task.sleep(for: .milliseconds(600))
        snap(app, "\(paper.rawValue)-page-\(language)")
        return try await headings(store, added.id)
    }

    /// A Spanish monthly calendar: the month, the days from Monday, notes.
    func testAMonthlyCalendarInSpanish() async throws {
        let written = try await addPage(.monthly, language: "es", region: "es_ES")
        XCTAssertEqual(Array(written.prefix(3)), ["Mes", "Lunes", "Martes"], "\(written)")
        XCTAssertEqual(written.count, 9)
    }

    /// A daily planner: the hours from 7 AM as an American clock writes them.
    func testADailyPlannerWithItsHours() async throws {
        // The system writes "7\u{202F}AM", with a narrow no-break space.
        let written = try await addPage(.daily, language: "en", region: "en_US")
            .map { $0.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") }
        XCTAssertEqual(Array(written.prefix(3)), ["Date", "Schedule", "7 AM"], "\(written)")
        XCTAssertEqual(written.count, 19)
    }

    func testTheHeadingsAreInTheReadersLanguage() async throws {
        try await addMeetingPage(language: "fr", title: "Réunion")
        try await addMeetingPage(language: "es", title: "Reunión")
    }
}
