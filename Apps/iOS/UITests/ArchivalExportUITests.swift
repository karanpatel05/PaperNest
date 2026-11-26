import XCTest
import PaperNestCore
import PaperNestStore

/// The export sheet's Archival Copy (PDF/A) switch. XCUITest cannot read the
/// file a Copy hands over, so the rules the file keeps are proved by the
/// engine (`PDFArchiveTests`); but the exporter checks every archival file
/// against those rules before handing it out and refuses one that breaks
/// them, so a Copy finishing here is that check passing on iOS's own
/// PDF writer. This proves the switch: off to start, hiding the password and
/// limits it cannot keep, an archival export finishing, the switch fixed off
/// for a PDF whose author set limits, and its name in en/fr/es.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class ArchivalExportUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var formFrame: CGRect?

    private func openExport(_ name: String, document: Data, language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papernest-archival-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(document, kind: .pdf, originalFilename: "\(name).pdf")
        _ = try await store.createItem(kind: .document, name: name, pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", name, "-PaperNestDebugShowExport", "YES",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        // The launch options give up quietly when the library is not ready
        // yet (seen once on a freshly booted iPhone): one more launch.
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
        let folder = URL(fileURLWithPath: "/tmp/pn-archival-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A switch's own knob, at the trailing end of its row: a tap on the
    /// label of a long row can miss it. Tapped once more if the first tap
    /// changed nothing.
    private func flip(_ toggle: XCUIElement) {
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if (toggle.value as? String) == before {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
    }

    func testAnArchivalCopyHidesWhatItCannotKeepAndExports() async throws {
        let app = try await openExport("Report", document: SyntheticDocuments.textPDF(pages: ["Quarterly report"]))
        defer { app.terminate() }
        // The form builds only the rows in sight, so each is scrolled to
        // before it is asked about.
        let password = app.secureTextFields["export-password"], printing = app.switches["export-allow-printing"]
        reveal(password, in: app)
        XCTAssertTrue(password.exists, "the password is offered for an ordinary PDF")
        // A password typed first: hidden with the switch on, and not used.
        password.tap()
        password.typeText("kept-out")
        // Return puts the keyboard away; over the form it would stop the scrolling.
        password.typeText("\n")
        reveal(printing, in: app)
        XCTAssertTrue(printing.exists, "the limits are offered for an ordinary PDF")
        let archival = app.switches["export-archival"]
        reveal(archival, in: app)
        XCTAssertTrue(archival.exists, "no archival switch for a PDF")
        XCTAssertEqual(archival.value as? String, "0", "an archival copy must be asked for")
        flip(archival)
        XCTAssertEqual(archival.value as? String, "1", "the switch did not turn on")
        // Looked for through the whole form, down and back up.
        reveal(password, in: app)
        XCTAssertFalse(password.exists, "a password offered for an archival copy")
        reveal(printing, in: app)
        XCTAssertFalse(printing.exists, "limits offered for an archival copy")
        let comments = app.switches["export-comments"]
        reveal(comments, in: app)
        XCTAssertTrue(comments.exists && !comments.isEnabled, "comments can be included in an archival copy")
        XCTAssertEqual(comments.value as? String, "0")
        let note = app.staticTexts["export-archival-note"]
        reveal(note, in: app)
        XCTAssertTrue(note.exists, "no note saying what an archival copy keeps")
        snap(app, "on")

        // The exporter refuses a file that breaks the rules: Copy finishing
        // is the archival check passing.
        let copy = app.buttons["export-destination-copy"]
        XCTAssertTrue(copy.isEnabled, "Copy is off for an archival copy")
        copy.tap()
        XCTAssertTrue(app.descendants(matching: .any)["export-copied"].waitForExistence(timeout: 60),
                      "the archival export did not finish")
        snap(app, "copied")
    }

    /// Printing limited by the document's author: an archival copy cannot
    /// keep it, so the switch is off, fixed, and the footer says why.
    func testAnAuthorsLimitLeavesNoArchivalCopy() async throws {
        let app = try await openExport("Application",
                                       document: SyntheticDocuments.restrictedPDF(pages: ["Application"], allowsCopying: false))
        defer { app.terminate() }
        let archival = app.switches["export-archival"]
        reveal(archival, in: app)
        XCTAssertTrue(archival.exists)
        XCTAssertEqual(archival.value as? String, "0")
        XCTAssertFalse(archival.isEnabled, "an archival copy offered against its author's limits")
        let note = app.staticTexts["export-archival-restricted"]
        reveal(note, in: app)
        XCTAssertTrue(note.exists, "the footer does not say why there is no archival copy")
        snap(app, "author")
    }

    func testTheArchivalSwitchInFrenchAndSpanish() async throws {
        for (language, label) in [("fr", "Copie d\u{2019}archivage (PDF/A)"), ("es", "Copia de archivo (PDF/A)")] {
            let app = try await openExport("Report", document: SyntheticDocuments.textPDF(pages: ["Rapport"]), language: language)
            let archival = app.switches["export-archival"]
            reveal(archival, in: app)
            XCTAssertTrue(archival.exists, "\(language): no switch")
            XCTAssertEqual(archival.label, label, "\(language): the switch's name")
            XCTAssertLessThanOrEqual(archival.frame.maxX, app.frame.maxX, "\(language): the switch runs off the screen")
            flip(archival)
            let note = app.staticTexts["export-archival-note"]
            reveal(note, in: app)
            XCTAssertTrue(note.exists, "\(language): no note")
            snap(app, "note-\(language)")
            app.terminate()
        }
    }
}
