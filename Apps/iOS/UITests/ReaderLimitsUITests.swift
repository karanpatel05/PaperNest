import XCTest
import PaperTackCore
import PaperTackStore

/// The export sheet's limits on readers. XCUITest cannot read the file a Copy
/// hands over, so what the file carries is proved by the engine
/// (`ReaderLimitsExportTests`) and the sheet's options
/// (`ReaderLimitsWorkflowTests`). This proves the switches: offered for a PDF
/// and not for a picture, a limited export completing, the footer read in
/// en/fr/es, and an author's limit shown off and fixed.
@MainActor final class ReaderLimitsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var formFrame: CGRect?

    private func openExport(_ name: String, document: Data, language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papertack-reader-limits-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(document, kind: .pdf, originalFilename: "\(name).pdf")
        _ = try await store.createItem(kind: .document, name: name, pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", name, "-PaperTackDebugShowExport", "YES",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        // The launch options that open the document and its export sheet
        // give up quietly when the library is not ready yet (seen once on a
        // freshly booted iPhone): one more launch, then a failure.
        if !app.buttons["export-format-pdf"].waitForExistence(timeout: 30) {
            app.terminate()
            app.launch()
        }
        XCTAssertTrue(app.buttons["export-format-pdf"].waitForExistence(timeout: 30), "the export sheet did not open")
        formFrame = nil
        return app
    }

    /// Scrolls the export form (not the page beside it on iPad) until
    /// `element` can be tapped above the bottom bar: down first, then up.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let form = app.collectionViews.containing(.button, identifier: "export-format-pdf").firstMatch
        if formFrame == nil, form.exists { formFrame = form.frame }
        let bar = app.buttons["export-destination-save"]
        func inSight() -> Bool {
            element.exists && element.isHittable && (!bar.exists || element.frame.maxY < bar.frame.minY - 8)
        }
        func drag(_ dy: CGFloat) {
            guard let frame = formFrame else { return dy < 0 ? app.swipeUp(velocity: .slow) : app.swipeDown(velocity: .slow) }
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        for _ in 0..<10 where !inSight() { drag(-220) }
        for _ in 0..<14 where !inSight() { drag(220) }
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-reader-limits-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A switch's own knob, at the trailing end of its row: a tap on the
    /// label of a long row can miss it. Tapped once more if the first tap
    /// changed nothing (seen once on iPad).
    private func flip(_ toggle: XCUIElement) {
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if (toggle.value as? String) == before {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
    }

    func testPrintingSwitchedOffExportsAndIsOfferedOnlyForAPDF() async throws {
        for language in ["en", "fr", "es"] {
            let app = try await openExport("Report", document: SyntheticDocuments.textPDF(pages: ["Quarterly report"]),
                                           language: language)
            defer { app.terminate() }
            let printing = app.switches["export-allow-printing"], copying = app.switches["export-allow-copying"]
            reveal(copying, in: app)
            XCTAssertTrue(printing.exists && copying.exists, "\(language): no limits for a PDF")
            XCTAssertEqual(printing.value as? String, "1", "\(language): printing does not start allowed")
            XCTAssertEqual(copying.value as? String, "1", "\(language): copying does not start allowed")
            XCTAssertTrue(printing.isEnabled && copying.isEnabled)
            XCTAssertFalse(app.descendants(matching: .any)["export-limits-author"].exists, "\(language): an author's note for a free PDF")
            reveal(printing, in: app)
            flip(printing)
            XCTAssertEqual(printing.value as? String, "0", "\(language): printing did not switch off")
            snap(app, "limits-\(language)")

            if language == "en" {
                // A picture cannot carry them: the switches go, and come back
                // as they were with PDF chosen again. Before the export: a
                // finished sheet takes no more choices.
                let jpeg = app.buttons["export-format-jpeg"], pdf = app.buttons["export-format-pdf"]
                reveal(jpeg, in: app)
                jpeg.tap()
                XCTAssertTrue(printing.waitForNonExistence(timeout: 5), "limits offered for a JPEG")
                XCTAssertFalse(copying.exists)
                reveal(pdf, in: app)
                pdf.tap()
                reveal(copying, in: app)
                XCTAssertEqual(printing.value as? String, "0", "the choice was lost going through JPEG")
            }

            let copy = app.buttons["export-destination-copy"]
            XCTAssertTrue(copy.isEnabled, "\(language): Copy is off with printing switched off")
            copy.tap()
            XCTAssertTrue(app.descendants(matching: .any)["export-copied"].waitForExistence(timeout: 30),
                          "\(language): the limited export did not finish")
            app.terminate()
        }
    }

    /// Copying switched off by the document's author: shown off, cannot be
    /// turned on, and the footer says why.
    func testAnAuthorsLimitIsShownOffAndFixed() async throws {
        let app = try await openExport("Application",
                                       document: SyntheticDocuments.restrictedPDF(pages: ["Application"], allowsCopying: false))
        defer { app.terminate() }
        let copying = app.switches["export-allow-copying"]
        reveal(copying, in: app)
        XCTAssertTrue(copying.exists)
        XCTAssertEqual(copying.value as? String, "0")
        XCTAssertFalse(copying.isEnabled, "copying can be turned on against its author")
        XCTAssertTrue(app.switches["export-allow-printing"].isEnabled, "printing, which the author allows, is fixed")
        let note = app.staticTexts["export-limits-author"]
        reveal(note, in: app)
        XCTAssertTrue(note.exists, "the footer does not say the author switched copying off")
        snap(app, "author")
    }
}
