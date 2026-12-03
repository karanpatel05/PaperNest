import XCTest
import PaperTackCore
import PaperTackStore

/// A flick across a document's page turns it (owner, 2026-12-03, the
/// GoodNotes quick wins): left for the next page, right for the one before,
/// nothing past either end, and nothing while zoomed in, where a drag pans.
@MainActor final class PageSwipeUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pt-swipe-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func openReport(withPicture: Bool = false) async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-swipe-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["First page", "Second page", "Third page"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Report.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: (0..<3).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let pages = try await store.pages(of: item.id)
        let first = try XCTUnwrap(pages.first)
        if withPicture {
            let staged = try store.assets.store(SyntheticDocuments.image(width: 100, height: 100, type: .png), kind: .png,
                                                originalFilename: nil)
            _ = try await store.placeImage(staged, on: first.id, frame: CGRect(x: 360, y: 300, width: 140, height: 140))
        }
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Report"]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 15))
        return (app, store, first.id)
    }

    private func waitForPage(_ app: XCUIApplication, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !(page.exists && page.label == label) { usleep(100_000) }
        XCTAssertEqual(page.exists ? page.label : "<absent>", label, file: file, line: line)
    }

    func testAFlickTurnsThePageButNotPastTheEndsOrWhileZoomedIn() async throws {
        let (app, _, _) = try await openReport()
        defer { app.terminate() }
        let page = app.images["document-page-image"]
        waitForPage(app, "Page 1 of 3")

        page.swipeLeft()
        waitForPage(app, "Page 2 of 3")
        page.swipeLeft()
        waitForPage(app, "Page 3 of 3")
        snap(app, "third")
        page.swipeLeft()
        usleep(800_000)
        waitForPage(app, "Page 3 of 3")
        page.swipeRight()
        waitForPage(app, "Page 2 of 3")
        page.swipeRight()
        waitForPage(app, "Page 1 of 3")
        page.swipeRight()
        usleep(800_000)
        waitForPage(app, "Page 1 of 3")

        // Zoomed in, a drag pans the page instead.
        page.pinch(withScale: 2.5, velocity: 2)
        usleep(800_000)
        app.images["document-page-image"].swipeLeft()
        usleep(800_000)
        waitForPage(app, "Page 1 of 3")
        snap(app, "zoomed")
    }

    /// A quick drag that moves a picture on the page moves the picture, and
    /// does not turn the page too (`PageGestures`).
    func testFlingingAPictureMovesItAndKeepsThePage() async throws {
        let (app, store, pageID) = try await openReport(withPicture: true)
        defer { app.terminate() }
        waitForPage(app, "Page 1 of 3")
        let picture = app.descendants(matching: .any)["movable-mark"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10), "the picture is not on the page")
        let placed = try await store.objects(on: pageID)
        let before = try XCTUnwrap(Self.pictureFrame(placed))
        let start = picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -160, dy: 0)), withVelocity: .fast,
                    thenHoldForDuration: 0)
        usleep(1_200_000)
        waitForPage(app, "Page 1 of 3")
        let deadline = Date().addingTimeInterval(5)
        var moved = false
        while Date() < deadline, !moved {
            let objects = try await store.objects(on: pageID)
            let now = Self.pictureFrame(objects)
            moved = (now?.minX ?? before.minX) < before.minX - 20
            if !moved { try await Task.sleep(for: .milliseconds(200)) }
        }
        XCTAssertTrue(moved, "the picture did not move")
        snap(app, "picture-moved")
    }

    private static func pictureFrame(_ objects: [PageObject]) -> CGRect? {
        for object in objects { if case .image(let picture) = object.payload { return picture.frame } }
        return nil
    }
}
