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

    private func launch(_ directory: URL, size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                         "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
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
        XCTAssertGreaterThanOrEqual(seeAll.frame.minY, heading.frame.maxY - 2,
                                    "See All is beside the heading: heading \(heading.frame), See All \(seeAll.frame)")
        XCTAssertGreaterThanOrEqual(seeAll.frame.height, 44)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "home-headings-axxl"; shot.lifetime = .keepAlways; add(shot)
    }
}
