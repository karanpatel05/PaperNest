import CoreGraphics
import XCTest
import PaperNestCore
import PaperNestStore

/// Date fields in Fill Form and what is said about a form's own scripts, end
/// to end: the sheet says the copy will not keep them, Choose a Date writes
/// today in the form's own pattern, the saved copy holds it (read back from
/// the library), and the export sheet adds its caveat once a limit is
/// switched on. Each test makes its own library. Screenshots:
/// `/tmp/pn-formdate-shots`.
@MainActor final class FormDateUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private typealias Spec = SyntheticDocuments.FormFieldSpec

    private struct Seeded {
        let directory: URL
        let store: LibraryStore
        let item: ItemID
    }

    /// "Lease": `due` (mm/dd/yyyy, empty), `born` (dd-mmm-yyyy, kept as a
    /// stream, 02-Jan-1990) and `customer`.
    private func seed() async throws -> Seeded {
        let directory = URL(fileURLWithPath: "/tmp/papernest-formdate-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let form = SyntheticDocuments.acroFormPDF(fields: [
            Spec(name: "due", script: #"AFDate_FormatEx("mm/dd/yyyy");"#),
            Spec(name: "born", value: "02-Jan-1990", script: #"AFDate_FormatEx("dd-mmm-yyyy");"#, scriptInStream: true),
            Spec(name: "customer"),
        ])
        let staged = try store.assets.store(form, kind: .pdf, originalFilename: "Lease.pdf")
        let item = try await store.createItem(kind: .document, name: "Lease", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(staged.id, index: 0)),
        ], assets: [staged])
        return Seeded(directory: directory, store: store, item: item.id)
    }

    private func launch(_ directory: URL, language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Lease", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"] + extra
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-formdate-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// The document open (from Home if the launch option missed it), then
    /// Fill Form.
    private func openFillForm(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        if !page.waitForExistence(timeout: 20) {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lease")).firstMatch
            if row.exists { row.tap() }
        }
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the document did not open", file: file, line: line)
        let fill = app.buttons["editor-fill-form"]
        app.revealInDocumentTools(fill, file: file, line: line)
        fill.tap()
        XCTAssertTrue(app.textFields["form-copy-name"].waitForExistence(timeout: 15), "Fill Form did not open", file: file, line: line)
    }

    /// Scrolls the form itself until the row exists and can be tapped: rows
    /// further down are not built until scrolled to.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let form = app.collectionViews.firstMatch
        for _ in 0..<10 where !(element.exists && element.isHittable) { form.swipeUp(velocity: .slow) }
        for _ in 0..<10 where !(element.exists && element.isHittable) { form.swipeDown(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) is not in reach", file: file, line: line)
    }

    /// The export form's frame, noted while its PDF tile is in it (the tile
    /// scrolls away): on iPad the form sits beside a list of pages, which a
    /// swipe on the first list would scroll instead.
    private var exportFormFrame: CGRect?

    /// Scrolls the export form, by dragging inside it, until `element` can
    /// be tapped above the bottom bar: down first, then up.
    private func revealInExport(_ element: XCUIElement, in app: XCUIApplication) {
        let form = app.collectionViews.containing(.button, identifier: "export-format-pdf").firstMatch
        if exportFormFrame == nil, form.exists { exportFormFrame = form.frame }
        let bar = app.buttons["export-destination-save"]
        func inSight() -> Bool {
            element.exists && element.isHittable && (!bar.exists || element.frame.maxY < bar.frame.minY - 8)
        }
        func drag(_ dy: CGFloat) {
            guard let frame = exportFormFrame else { return dy < 0 ? app.swipeUp(velocity: .slow) : app.swipeDown(velocity: .slow) }
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        for _ in 0..<10 where !inSight() { drag(-220) }
        for _ in 0..<14 where !inSight() { drag(220) }
    }

    /// Today in mm/dd/yyyy on the Gregorian calendar, as the field gets it.
    private func today(_ date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%02d/%02d/%04d", c.month ?? 0, c.day ?? 0, c.year ?? 0)
    }

    /// The value another reader stores for each of the copy's fields.
    private func storedValues(_ store: LibraryStore, besides original: ItemID) async throws -> [String: String] {
        var copies: [PaperNestCore.LibraryItem] = []
        for _ in 0..<150 {
            copies = try await store.items(in: .all).map(\.item).filter { $0.id != original }
            if !copies.isEmpty { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        let copy = try XCTUnwrap(copies.first, "no copy was saved")
        let pages = try await store.pages(of: copy.id)
        let asset = try XCTUnwrap(pages.first?.content.assetID)
        let data = try await store.assetData(asset).0
        let document = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        return withExtendedLifetime(document) {
            var values: [String: String] = [:]
            var form: CGPDFDictionaryRef?, fields: CGPDFArrayRef?
            guard let catalog = document.catalog, CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
                  CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return values }
            for index in 0..<CGPDFArrayGetCount(fields) {
                var field: CGPDFDictionaryRef?, title: CGPDFStringRef?, text: CGPDFStringRef?
                guard CGPDFArrayGetDictionary(fields, index, &field), let field,
                      CGPDFDictionaryGetString(field, "T", &title), let title,
                      let key = CGPDFStringCopyTextString(title) as String? else { continue }
                if CGPDFDictionaryGetString(field, "V", &text), let text { values[key] = CGPDFStringCopyTextString(text) as String? }
            }
            return values
        }
    }

    func testChooseADateSaveTheCopyAndSeeTheScriptsNote() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory)
        defer { app.terminate() }
        openFillForm(app)
        let note = app.descendants(matching: .any)["form-scripts-note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "Fill Form does not say the form's scripts are not kept")

        // born: a date already, shown in the picker, written as the form has it.
        let bornWritten = app.staticTexts["form-date-written-born"]
        reveal(bornWritten, in: app)
        XCTAssertEqual(bornWritten.value as? String, "02-Jan-1990")
        XCTAssertTrue(app.descendants(matching: .any)["form-date-born"].firstMatch.exists, "no date picker for born")

        // due: empty, so Choose a Date, which writes today in mm/dd/yyyy.
        let choose = app.buttons["form-date-choose-due"]
        reveal(choose, in: app)
        let before = today()
        choose.tap()
        let written = app.staticTexts["form-date-written-due"]
        XCTAssertTrue(written.waitForExistence(timeout: 5), "choosing a date wrote nothing")
        let after = today()
        XCTAssertTrue([before, after].contains(written.value as? String ?? ""), "\(written.value ?? "nil") is not today")
        XCTAssertTrue(app.descendants(matching: .any)["form-date-due"].firstMatch.exists, "no date picker for due")
        snap(app, "dates")

        let save = app.buttons["form-save-copy"]
        save.tap()
        let off = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: save)
        XCTAssertEqual(XCTWaiter().wait(for: [off], timeout: 30), .completed, "the copy was not saved")
        let stored = try await storedValues(seeded.store, besides: seeded.item)
        XCTAssertTrue([before, after].contains(stored["due"] ?? ""), "stored \(stored["due"] ?? "nil")")
        XCTAssertEqual(stored["born"], "02-Jan-1990")
    }

    /// The export sheet: fields kept, and with a limit switched on, the
    /// caveat that the form's own scripts are not.
    func testTheExportSheetSaysTheScriptsAreNotKeptWithALimit() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory, extra: ["-PaperNestDebugShowExport", "YES"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["export-format-pdf"].waitForExistence(timeout: 30), "the export sheet did not open")
        let caveat = app.staticTexts["export-form-scripts"]
        XCTAssertFalse(caveat.exists, "the caveat shows for the untouched export, which keeps the scripts")
        let printing = app.switches["export-allow-printing"]
        revealInExport(printing, in: app)
        printing.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(printing.value as? String, "0")
        let kept = app.staticTexts["export-form-fields"]
        revealInExport(kept, in: app)
        for _ in 0..<20 where !caveat.exists { usleep(250_000) }
        XCTAssertEqual(kept.value as? String, "kept")
        XCTAssertTrue(caveat.exists, "no caveat that the form's scripts are not kept")
        snap(app, "export-caveat")
    }

    /// The note and the date rows on a phone in French.
    func testTheDateRowsInFrench() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory, language: "fr")
        defer { app.terminate() }
        openFillForm(app)
        let choose = app.buttons["form-date-choose-due"]
        reveal(choose, in: app)
        XCTAssertEqual(choose.label, "Choisir une date")
        choose.tap()
        XCTAssertTrue(app.staticTexts["form-date-written-due"].waitForExistence(timeout: 5))
        snap(app, "dates-fr")
    }
}
