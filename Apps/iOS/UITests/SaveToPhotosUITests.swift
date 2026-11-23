import XCTest
import PaperNestCore
import PaperNestStore

/// The export sheet's Photos destination, through the real photo library of
/// the Simulator. Add-only access is granted before the run
/// (`simctl privacy grant photos-add`); the run counts the files in the
/// Simulator's own photo folder before and after, so what landed there is
/// checked as well as what the sheet says.
@MainActor final class SaveToPhotosUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testTwoPagesGoToPhotosAsTwoPictures() async throws {
        continueAfterFailure = false
        let base = URL(fileURLWithPath: "/tmp/papernest-photos-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let store = try LibraryStore(directory: base)
        let pdf = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Receipt 1042", "Receipt 1043"]),
                                         kind: .pdf, originalFilename: "Receipts.pdf")
        _ = try await store.createItem(kind: .document, name: "Receipts", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(pdf.id, index: 0)),
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(pdf.id, index: 1)),
        ], assets: [pdf])

        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", base.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Receipts", "-PaperNestDebugShowExport", "YES",
                               "-AppleLanguages", "(en)"]
        app.launch()
        defer { app.terminate() }
        let jpeg = app.buttons["export-format-jpeg"]
        XCTAssertTrue(jpeg.waitForExistence(timeout: 20), "the export sheet did not open")
        let photos = app.buttons["export-destination-photos"]
        XCTAssertFalse(photos.exists, "Photos is offered for a PDF")
        jpeg.tap()
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "no Photos destination for JPEG")

        // Two pages as one ZIP: not something Photos can take, and said so.
        let bar = app.buttons["export-destination-save"]
        let separate = app.buttons["Separate Files"]
        let zip = app.buttons["One ZIP Archive"]
        // Dragged inside the form itself: on an iPad the sheet is centred,
        // and a swipe across the whole window can miss it. Its frame is read
        // once, before the format tiles scroll out of the query.
        let formFrame = app.collectionViews.containing(.button, identifier: "export-format-pdf").firstMatch.frame
        func reveal(_ element: XCUIElement) {
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: formFrame.midX, dy: formFrame.midY))
            for _ in 0..<8 where !element.exists || !element.isHittable
                || (bar.exists && element.frame.maxY > bar.frame.minY) {
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)),
                            withVelocity: .slow, thenHoldForDuration: 0.15)
            }
        }
        reveal(zip)
        if zip.exists { zip.tap() }
        XCTAssertFalse(photos.isEnabled, "Photos is offered for a ZIP")
        XCTAssertTrue(app.staticTexts["export-photos-archive"].exists, "no word on why Photos is off")

        reveal(separate)
        separate.tap()
        XCTAssertTrue(photos.isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(isPad ? "ipad" : "iphone")-photos-destination"
        shot.lifetime = .keepAlways
        add(shot)
        photos.tap()

        let saved = app.descendants(matching: .any)["export-saved-photos"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 30), "nothing said it was added to Photos")
        XCTAssertEqual(saved.value as? String, "2")
        let done = XCTAttachment(screenshot: app.screenshot())
        done.name = "\(isPad ? "ipad" : "iphone")-photos-added"
        done.lifetime = .keepAlways
        add(done)
    }
}
