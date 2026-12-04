import CoreGraphics
import XCTest
import PaperTackCore
import PaperTackStore

/// Found by the accessibility audit (2026-12-04): Home's See All buttons and
/// Profile's Restore Purchases and Manage Subscription were as tall as their
/// words (17–18 points), and at accessibility sizes Home's "Recent Documents"
/// broke in the middle of a word beside See All.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class AccessibilityTargetsUITests: XCTestCase {
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func library() async throws -> URL {
        let directory = URL(fileURLWithPath: "/tmp/papertack-a11y-targets-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 612, height: 792), content: .template(.lined))]
        _ = try await store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        _ = try await store.createItem(kind: .notebook, name: "Art History", pages: page, assets: [])
        _ = try await store.createFolder(named: "Coursework")
        return directory
    }

    private func launch(_ directory: URL, size: String? = nil, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        let locale = ["en": "en_US", "fr": "fr_FR", "es": "es_ES"][language] ?? "en_US"
        var arguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                         "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        if let size { arguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launchArguments = arguments
        app.launch()
        return app
    }

    /// The whole 44 points takes the tap: the control's own frame is that
    /// tall, not only the space around it.
    func testSeeAllAndTheSubscriptionLinksAreAtLeast44PointsTall() async throws {
        let app = launch(try await library())
        defer { app.terminate() }
        for id in ["home-see-all", "home-folders-all"] {
            let control = element(id, in: app)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "no \(id)")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(id) is \(control.frame.height) points tall")
        }
        element("home-profile", in: app).tap()
        for id in ["pro-restore", "pro-manage"] {
            let control = element(id, in: app)
            XCTAssertTrue(control.waitForExistence(timeout: 10), "no \(id)")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(id) is \(control.frame.height) points tall")
        }
    }

    /// Found by the audit at the largest text size (2026-12-04): with no
    /// bookmarks, the empty browser's privacy note stopped after a few lines
    /// ("…The…"). Xcode's own clipped-text audit must not find it cut off.
    func testAtTheLargestSizeTheBrowsersPrivacyNoteIsWhole() async throws {
        let app = launch(try await library(), size: "UICTContentSizeCategoryAccessibilityXXXL")
        defer { app.terminate() }
        if UIDevice.current.userInterfaceIdiom == .pad {
            // An iPad has the web browser in its sidebar, and no Library menu
            // (TEST_MATRIX, QA, 2026-12-04).
            let row = element("sidebar-web", in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 30), "no Web Browser in the sidebar at this size")
            row.tap()
        } else {
            let menu = app.buttons["home-navigation-menu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 30), "no Library menu at this size")
            menu.tap()
            let browser = element("browser-tab", in: app)
            XCTAssertTrue(browser.waitForExistence(timeout: 5), "no Web Browser in the Library menu")
            browser.tap()
        }
        let note = element("web-privacy", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 15), "no privacy note")
        var clipped: [String] = []
        try app.performAccessibilityAudit(for: .textClipped) { issue in
            if issue.element?.identifier == "web-privacy" { clipped.append(issue.compactDescription) }
            return true // the address field's placeholder is flagged too, and fits (TEST_MATRIX)
        }
        XCTAssertEqual(clipped, [], "the privacy note is cut off")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "browser-axxxl"; shot.lifetime = .keepAlways; add(shot)
    }

    private func openAllDocuments(_ app: XCUIApplication) {
        if UIDevice.current.userInterfaceIdiom == .pad {
            // An iPad has All Documents in its sidebar, and no Files tab.
            let row = element("sidebar-documents", in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 30), "no All Documents in the sidebar")
            row.tap()
            return
        }
        if !element("home-files", in: app).exists, app.buttons["home-navigation-menu"].waitForExistence(timeout: 30) {
            app.buttons["home-navigation-menu"].tap() // the tab bar is a Library menu at accessibility sizes
        }
        let files = element("home-files", in: app)
        XCTAssertTrue(files.waitForExistence(timeout: 30), "no Files")
        files.tap()
        let documents = app.cells.containing(.any, identifier: "files-documents").firstMatch
        XCTAssertTrue(documents.waitForExistence(timeout: 10), "no All Documents in Files")
        documents.tap()
    }

    private func folderCard(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@",
                                         "library-folder-", "library-folder-parent")).firstMatch
    }

    /// Found by the audit at the largest text size (2026-12-04): words broke
    /// in the middle in the Files tab ("Coursewo" / "rk") and the library
    /// ("Rece" / "nt", "Favor" / "ites", "Coursew" / "ork"). The Files rows
    /// show words only, the two filters stack, and a folder card is as wide
    /// as its name needs (it was a fixed 180 points, 204 with its padding).
    func testAtTheLargestSizeFilesAndTheLibraryKeepTheirWordsWhole() async throws {
        let app = launch(try await library(), size: "UICTContentSizeCategoryAccessibilityXXXL")
        defer { app.terminate() }
        if UIDevice.current.userInterfaceIdiom == .pad {
            // An iPad has no Files tab: its sidebar has shown words only at
            // accessibility sizes all along (`usesLargeSidebar`), so only the
            // library is checked there.
            openAllDocuments(app)
        } else {
            if !element("home-files", in: app).exists, app.buttons["home-navigation-menu"].waitForExistence(timeout: 30) {
                app.buttons["home-navigation-menu"].tap()
            }
            let files = element("home-files", in: app)
            XCTAssertTrue(files.waitForExistence(timeout: 30), "no Files")
            files.tap()
            XCTAssertTrue(element("sidebar-folder", in: app).waitForExistence(timeout: 10), "no folder row")
            // The folder row is the one whose word broke. The audit also flags
            // All Documents, which is whole on screen (TEST_MATRIX, slice 5).
            var clipped: [String] = []
            try app.performAccessibilityAudit(for: .textClipped) { issue in
                if issue.element?.identifier == "sidebar-folder" { clipped.append(issue.element?.label ?? "") }
                return true
            }
            XCTAssertEqual(clipped, [], "the folder's name is cut off")
            let rows = XCTAttachment(screenshot: app.screenshot())
            rows.name = "files-axxxl"; rows.lifetime = .keepAlways; add(rows)

            let documents = app.cells.containing(.any, identifier: "files-documents").firstMatch
            XCTAssertTrue(documents.waitForExistence(timeout: 10), "no All Documents in Files")
            documents.tap()
        }
        let recent = element("library-filter-recent", in: app), favorites = element("library-filter-favorites", in: app)
        XCTAssertTrue(recent.waitForExistence(timeout: 10) && favorites.exists, "no filters")
        XCTAssertGreaterThanOrEqual(favorites.frame.minY, recent.frame.maxY - 1,
                                    "the filters are side by side: Recent \(recent.frame), Favorites \(favorites.frame)")
        let card = folderCard(in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5), "no folder card")
        XCTAssertGreaterThan(card.frame.width, 205, "the folder card is \(card.frame.width) points wide")
        let library = XCTAttachment(screenshot: app.screenshot())
        library.name = "library-axxxl"; library.lifetime = .keepAlways; add(library)
    }

    /// QA, 2026-12-04: in Spanish at the largest size "Eliminados
    /// recientemente" still broke in the middle ("recientement" / "e"), a word
    /// longer than the row, which the English test cannot see. Whole, it is
    /// two lines; broken, three. A line is taller than the row's padding, so
    /// two lines stay under twice the height of Favoritos (one line) and three
    /// go over it. The phone's Files tab only: an iPad's sidebar is wider.
    func testInSpanishAtTheLargestSizeRecentlyDeletedKeepsItsWordsWhole() async throws {
        if UIDevice.current.userInterfaceIdiom == .pad {
            throw XCTSkip("The Files tab is the phone's; an iPad's sidebar is wider.")
        }
        let app = launch(try await library(), size: "UICTContentSizeCategoryAccessibilityXXXL", language: "es")
        defer { app.terminate() }
        let menu = app.buttons["home-navigation-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "no Library menu at this size")
        menu.tap()
        let files = element("home-files", in: app)
        XCTAssertTrue(files.waitForExistence(timeout: 10), "no Files in the Library menu")
        files.tap()
        let deleted = element("files-recently-deleted", in: app), favorites = element("files-favorites", in: app)
        XCTAssertTrue(deleted.waitForExistence(timeout: 10) && favorites.exists, "no Files rows")
        XCTAssertEqual(deleted.label, "Eliminados recientemente")
        XCTAssertLessThan(deleted.frame.height, favorites.frame.height * 2,
                          "Eliminados recientemente takes three lines: \(deleted.frame.height) points against Favoritos' \(favorites.frame.height)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "files-es-axxxl"; shot.lifetime = .keepAlways; add(shot)
    }

    /// At the default size nothing of that changes: the filters side by side,
    /// a folder card 100 points wide (124 with its padding).
    func testAtTheDefaultSizeTheLibraryFiltersStaySideBySide() async throws {
        let app = launch(try await library())
        defer { app.terminate() }
        openAllDocuments(app)
        let recent = element("library-filter-recent", in: app), favorites = element("library-filter-favorites", in: app)
        XCTAssertTrue(recent.waitForExistence(timeout: 10) && favorites.exists, "no filters")
        XCTAssertEqual(favorites.frame.minY, recent.frame.minY, accuracy: 1, "the filters are not side by side")
        let card = folderCard(in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5), "no folder card")
        XCTAssertEqual(card.frame.width, 124, accuracy: 1)
    }

    /// At an accessibility size, See All goes under the heading, which keeps
    /// its words whole, rather than squeezing it beside the heading.
    func testAtAnAccessibilitySizeSeeAllGoesUnderTheHeading() async throws {
        let app = launch(try await library(), size: "UICTContentSizeCategoryAccessibilityXL")
        defer { app.terminate() }
        let heading = element("home-recent-heading", in: app)
        let seeAll = element("home-see-all", in: app)
        XCTAssertTrue(heading.waitForExistence(timeout: 30), "no Recent Documents heading")
        XCTAssertTrue(seeAll.waitForExistence(timeout: 5), "no See All")
        XCTAssertEqual(heading.label, "Recent Documents")
        if seeAll.frame.minY < heading.frame.maxY - 2 {
            // Beside it only where both fit on one line: an iPad has the room,
            // and ViewThatFits keeps See All there (TEST_MATRIX, QA, 2026-12-04).
            // The heading is then one line, as tall as My Folders' short one.
            let oneLine = element("home-folders-heading", in: app)
            XCTAssertTrue(oneLine.waitForExistence(timeout: 5), "no My Folders heading")
            XCTAssertEqual(heading.frame.height, oneLine.frame.height, accuracy: 2,
                           "See All is beside a heading that wraps: heading \(heading.frame), See All \(seeAll.frame)")
        }
        XCTAssertGreaterThanOrEqual(seeAll.frame.height, 44)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "home-headings-axxl"; shot.lifetime = .keepAlways; add(shot)
    }
}
