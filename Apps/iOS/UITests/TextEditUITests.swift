import XCTest
import PaperTackCore
import PaperTackStore

/// Edit Text on a PDF's own words: press a word, tap Edit Text, retype it in
/// the editor that opens in its place, and Undo brings the old word back.
/// What the exported file holds is proved by `TextEditExportTests`.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class TextEditUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-text-edit-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// One page of a digital PDF whose first line is "Total due 40", in
    /// 18-point Helvetica from x = 72 with its baseline 140 points down a
    /// 612 × 792 page.
    private func openBill(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-text-edit-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["Total due 40\nKeep this line"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Bill.pdf")
        let item = try await store.createItem(kind: .document, name: "Bill", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let pageID = try await store.pages(of: item.id)[0].id
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Bill",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store, pageID)
    }

    private func waitFor(_ what: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line,
                         _ condition: () async throws -> Bool) async rethrows {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await condition() { break }
            try? await Task.sleep(for: .milliseconds(150))
        }
        let met = try await condition()
        XCTAssertTrue(met, what, file: file, line: line)
    }

    /// Presses and holds on the "40" of "Total due 40".
    private func selectFigure(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async {
        let page = app.images["document-page-image"]
        XCTAssertTrue(page.waitForExistence(timeout: 10), file: file, line: line)
        let selection = app.descendants(matching: .any).matching(identifier: "text-selection").firstMatch
        XCTAssertTrue(selection.waitForExistence(timeout: 10), "the page's words were not read", file: file, line: line)
        page.coordinate(withNormalizedOffset: CGVector(dx: 160.0 / 612, dy: 134.0 / 792)).press(forDuration: 0.9)
        await waitFor("pressing the figure did not select it", file: file, line: line) {
            (selection.value as? String) == "40"
        }
    }

    private func edits(_ store: LibraryStore, _ page: PageID) async throws -> [TextBox] {
        try await store.objects(on: page).compactMap { object in
            if case .text(let box) = object.payload, box.covers != nil { return box }
            return nil
        }
    }

    func testEditTextReplacesAWordAndUndoBringsItBack() async throws {
        let (app, store, page) = try await openBill()
        defer { app.terminate() }
        await selectFigure(in: app)
        let edit = app.buttons["text-selection-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "no Edit Text in the selection bar")
        XCTAssertEqual(edit.label, "Edit Text")
        snap(app, "selected")
        edit.tap()

        let editor = app.textViews["inline-text-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "the words did not open to be retyped")
        XCTAssertEqual(editor.value as? String, "40")
        try await waitFor("the edit was not saved with its patch") { try await edits(store, page).count == 1 }
        // The opened words start selected: typing replaces them.
        editor.typeText("45")
        XCTAssertEqual(editor.value as? String, "45", "the editor holds the wrong words")
        snap(app, "retyping")
        // Settled first: the keyboard moves the sheet after typing (SettledTap.swift).
        app.buttons["inline-text-done"].tapWhenSettled(in: app)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        try await waitFor("the new words were not saved") { try await edits(store, page).first?.text == "45" }
        let after = try await edits(store, page).map(\.text)
        XCTAssertEqual(after, ["45"], "saved: \(after)")
        let saved = try await edits(store, page)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.covers?.count, 1, "retyping lost the patch over the old words")
        // The old word is no longer the page's: the text selection cannot pick it.
        snap(app, "edited")

        let undo = app.buttons["notebook-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        try await waitFor("Undo did not take back the retyping") { try await edits(store, page).first?.text == "40" }
        undo.tap()
        try await waitFor("Undo did not take the edit away") { try await edits(store, page).isEmpty }
    }

    func testEditTextInFrenchAndSpanish() async throws {
        for (language, label) in [("fr", "Modifier le texte"), ("es", "Editar texto")] {
            let (app, _, _) = try await openBill(language: language)
            await selectFigure(in: app)
            let edit = app.buttons["text-selection-edit"]
            XCTAssertTrue(edit.waitForExistence(timeout: 5), "\(language): no Edit Text")
            XCTAssertEqual(edit.label, label, "\(language)")
            XCTAssertLessThanOrEqual(edit.frame.maxX, app.frame.maxX, "\(language): the bar runs off the screen")
            snap(app, "bar-\(language)")
            app.terminate()
        }
    }

    // MARK: - Pictures

    /// A page with a 200 × 150 picture whose centre is 200 points from the
    /// left and 317 down a 612 × 792 page.
    private func openFlyer(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-picture-edit-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        let bitmap = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        bitmap.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)); bitmap.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        ctx.draw(bitmap.makeImage()!, in: CGRect(x: 100, y: 400, width: 200, height: 150))
        ctx.endPDFPage(); ctx.closePDF()
        let asset = try store.assets.store(data as Data, kind: .pdf, originalFilename: "Flyer.pdf")
        let item = try await store.createItem(kind: .document, name: "Flyer", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let pageID = try await store.pages(of: item.id)[0].id
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Flyer",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store, pageID)
    }

    private func pressPicture(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        XCTAssertTrue(page.waitForExistence(timeout: 10), file: file, line: line)
        let bar = app.descendants(matching: .any)["picture-actions"]
        for _ in 0..<3 where !bar.exists {
            page.coordinate(withNormalizedOffset: CGVector(dx: 200.0 / 612, dy: 317.0 / 792)).press(forDuration: 0.9)
            _ = bar.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(bar.exists, "pressing the picture did not pick it", file: file, line: line)
    }

    func testEditPictureLiftsItAndUndoPutsItBack() async throws {
        let (app, store, page) = try await openFlyer()
        defer { app.terminate() }
        pressPicture(in: app)
        let edit = app.buttons["picture-edit"]
        XCTAssertEqual(edit.label, "Edit Picture")
        snap(app, "picture-picked")
        edit.tap()
        try await waitFor("the picture was not lifted over a patch") { try await store.objects(on: page).count == 2 }
        let objects = try await store.objects(on: page)
        guard case .text(let patch)? = objects.first?.payload, case .image(let picture)? = objects.last?.payload else {
            XCTFail("expected a patch and the picture above it: \(objects.map(\.payload.kind))"); return
        }
        XCTAssertEqual(patch.covers?.count, 1)
        XCTAssertEqual(picture.frame.width, 200, accuracy: 0.5)
        snap(app, "picture-lifted")
        let undo = app.buttons["notebook-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        try await waitFor("Undo did not put the picture back") { try await store.objects(on: page).isEmpty }
    }

    func testRemovePictureLeavesAPatch() async throws {
        let (app, store, page) = try await openFlyer()
        defer { app.terminate() }
        pressPicture(in: app)
        app.buttons["picture-remove"].tap()
        try await waitFor("the picture was not removed") { try await store.objects(on: page).count == 1 }
        // A patched picture is not offered again.
        let pageImage = app.images["document-page-image"]
        pageImage.coordinate(withNormalizedOffset: CGVector(dx: 200.0 / 612, dy: 317.0 / 792)).press(forDuration: 0.9)
        XCTAssertFalse(app.descendants(matching: .any)["picture-actions"].waitForExistence(timeout: 3))
    }

    func testPictureBarInFrenchAndSpanish() async throws {
        for (language, edit, remove) in [("fr", "Modifier l\u{2019}image", "Supprimer l\u{2019}image"),
                                         ("es", "Editar imagen", "Quitar imagen")] {
            let (app, _, _) = try await openFlyer(language: language)
            pressPicture(in: app)
            XCTAssertEqual(app.buttons["picture-edit"].label, edit, language)
            XCTAssertEqual(app.buttons["picture-remove"].label, remove, language)
            XCTAssertLessThanOrEqual(app.buttons["picture-remove"].frame.maxX, app.frame.maxX, "\(language): off the screen")
            snap(app, "picture-bar-\(language)")
            app.terminate()
        }
    }
}
