import XCTest
import PaperNestCore
import PaperNestStore

/// A PDF with sticky notes in it, sent from another app (the DEBUG seam
/// `-PaperNestDebugReceive` hands it to the real importer): each note opens
/// as PaperNest's own placed note where its icon sat, can be edited and
/// dragged, and the file's own icon is not left behind on the page. The
/// library is read back from disk. Screenshots: `/tmp/pn-pdfnotes-shots`.
@MainActor final class PDFNotesUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The note's icon in the file: 24 points square at (300, 400) in PDF
    /// space, so its centre is (312, 380) in the page's source space.
    private let icon = CGRect(x: 300, y: 400, width: 24, height: 24)
    private let spot = CommentSpot(x: 312, y: 792 - 412)

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-pdfnotes-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Where a source spot is drawn on screen (a 612 × 792 page, not turned
    /// or cropped, so the page is the source scaled).
    private func screenPoint(of spot: CommentSpot, _ app: XCUIApplication) -> CGPoint {
        let page = app.images["document-page-image"].frame
        return CGPoint(x: page.minX + CGFloat(spot.x) / 612 * page.width, y: page.minY + CGFloat(spot.y) / 792 * page.height)
    }

    /// Pixels of the file's note icon in a box `radius` points around `point`
    /// of the screen. The icon is a yellow square, which some renders draw
    /// black (iPad, iOS 27); both lack blue, unlike the white page and
    /// PaperNest's purple note.
    private func iconPixels(around point: CGPoint, radius: CGFloat, in screenshot: XCUIScreenshot) -> Int {
        guard let image = screenshot.image.cgImage else { return -1 }
        let scale = CGFloat(image.width) / screenshot.image.size.width
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        let minX = max(0, Int((point.x - radius) * scale)), maxX = min(width - 1, Int((point.x + radius) * scale))
        let minY = max(0, Int((point.y - radius) * scale)), maxY = min(height - 1, Int((point.y + radius) * scale))
        guard minX < maxX, minY < maxY else { return -1 }
        for y in minY...maxY {
            for x in minX...maxX {
                let i = (y * width + x) * 4
                if pixels[i + 2] < 110 { count += 1 }
            }
        }
        return count
    }

    /// Icon pixels at the icon's spot, looked at again for up to five
    /// seconds until there are at least `wanted`: the page is drawn a moment
    /// after it appears.
    private func iconDrawn(_ app: XCUIApplication, atLeast wanted: Int) -> Int {
        var found = 0
        for _ in 0..<25 {
            found = iconPixels(around: screenPoint(of: spot, app), radius: 4, in: app.screenshot())
            if found >= wanted { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return found
    }

    private func comments(_ store: LibraryStore, _ page: PageID,
                          until condition: ([PageObject]) -> Bool) async throws -> [PageObject] {
        var found = try await store.objects(on: page).filter { $0.commentText != nil }
        for _ in 0..<100 where !condition(found) {
            try await Task.sleep(for: .milliseconds(100))
            found = try await store.objects(on: page).filter { $0.commentText != nil }
        }
        return found
    }

    func testAPDFsNotesOpenAsPaperNestNotesThatCanBeEditedAndMoved() async throws {
        continueAfterFailure = false
        let base = URL(fileURLWithPath: "/tmp/papernest-pdfnotes-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let sent = base.appendingPathComponent("Reviewed report.pdf")
        try SyntheticDocuments.notesPDF(pages: [
            (text: "Quarterly report", notes: [
                SyntheticNote("Check the total", rect: icon, author: "Ana"),
                SyntheticNote("Agreed, fixed it", rect: icon, author: "Ben", replyTo: 0),
            ], freeText: nil),
        ]).write(to: sent)

        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", library.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugReceive", sent.path, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "the sent PDF did not open")

        // One note, the reply in its thread, where the file's icon sat.
        let note = app.buttons["placed-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the file's note is not a PaperNest note")
        XCTAssertEqual(app.buttons.matching(identifier: "placed-note").count, 1, "the reply became a note of its own")
        XCTAssertTrue(note.label.hasPrefix("Note: Check the total"), "label: \(note.label)")
        let noteFrame = note.frame
        let expected = screenPoint(of: spot, app)
        XCTAssertLessThanOrEqual(abs(noteFrame.midX - expected.x), 6, "note at \(noteFrame), icon at \(expected)")
        XCTAssertLessThanOrEqual(abs(noteFrame.midY - expected.y), 6, "note at \(noteFrame), icon at \(expected)")
        snap(app, "opened")

        // Read back: the page says its notes were taken in.
        let store = try LibraryStore(directory: library)
        let received = try await store.items(in: .folder(.inbox))
        let item = try XCTUnwrap(received.first?.item)
        let pages = try await store.pages(of: item.id)
        let page = try XCTUnwrap(pages.first)
        XCTAssertTrue(page.pdfNotesTakenIn)
        var saved = try await comments(store, page.id) { $0.count == 1 }
        XCTAssertEqual(saved.first?.commentText, "Check the total")
        XCTAssertEqual(saved.first?.commentReplies.map(\.text), ["Agreed, fixed it"])
        XCTAssertEqual(saved.first?.commentReplies.first?.author, "Ben")
        XCTAssertEqual(saved.first?.commentSpot, spot)

        // Editable: the words are PaperNest's now.
        note.tap()
        let text = app.textViews["comment-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "a tap on the note did not open it")
        XCTAssertEqual(text.value as? String, "Check the total")
        let reply = app.buttons["comment-reply-0"]
        XCTAssertTrue(reply.exists, "the reply is not under the note")
        XCTAssertTrue(reply.label.contains("Ben") && reply.label.contains("Agreed, fixed it"), "reply: \(reply.label)")
        text.tap()
        text.typeText(" Checked")
        app.buttons["comment-save"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "the editor stayed open")
        saved = try await comments(store, page.id) { $0.first?.commentText?.contains("Checked") == true }
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved.first?.commentText?.contains("Checked") == true, "the edit was not saved: \(String(describing: saved.first?.commentText))")
        XCTAssertEqual(saved.first?.commentReplies.map(\.text), ["Agreed, fixed it"], "new words lost the thread")

        // Dragged away, it leaves plain paper: the file does not draw its own copy.
        let shown = app.images["document-page-image"].frame
        let away = CGPoint(x: shown.minX + shown.width * 0.25, y: shown.minY + shown.height * 0.75)
        let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: window.withOffset(CGVector(dx: away.x, dy: away.y)))
        saved = try await comments(store, page.id) { $0.first?.commentSpot != spot }
        XCTAssertNotEqual(saved.first?.commentSpot, spot, "the drag did not move the note")
        XCTAssertTrue(saved.first?.commentText?.contains("Checked") == true, "the drag changed the words")
        let left = screenPoint(of: spot, app)
        XCTAssertGreaterThan(abs(note.frame.midX - left.x) + abs(note.frame.midY - left.y), 40, "the note did not move on screen")
        let screenshot = app.screenshot()
        snap(app, "moved")
        XCTAssertEqual(iconPixels(around: left, radius: 10, in: screenshot), 0,
                       "the file's own note icon is still drawn where the note was")
        let marks = try await store.objects(on: page.id)
        XCTAssertTrue(marks.allSatisfy { $0.commentText != nil }, "the drag drew on the page")
    }

    /// A PDF imported before notes were taken in at import: its file draws the
    /// note's icon, and Comments offers Make File's Notes Editable. Made
    /// editable, the note is PaperNest's and the icon goes; Undo gives it back
    /// to the file and Redo takes it in again.
    func testAnOlderDocumentsNotesAreMadeEditableFromCommentsAndUndone() async throws {
        continueAfterFailure = false
        let base = URL(fileURLWithPath: "/tmp/papernest-pdfnotes-old-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        let data = SyntheticDocuments.notesPDF(pages: [
            (text: "Quarterly report", notes: [SyntheticNote("Check the total", rect: icon, author: "Ana")], freeText: nil),
        ])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Report.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let seeded = try await store.pages(of: item.id)
        let pageID = try XCTUnwrap(seeded.first?.id)

        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", library.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Report", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        // `-PaperNestDebugOpenItem` can run before the library is ready; then
        // the document is opened from Recent, as a person would.
        if !app.buttons["editor-panels"].waitForExistence(timeout: 15) {
            let recent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Report,")).firstMatch
            if recent.waitForExistence(timeout: 5) { recent.tap() }
        }
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "the document did not open")
        XCTAssertFalse(app.buttons["placed-note"].exists, "a note from before is already PaperNest's")
        // The file's icon, once the page has been drawn (a moment longer on iPad).
        let drawn = iconDrawn(app, atLeast: 21)
        snap(app, "older-before")
        XCTAssertGreaterThan(drawn, 20, "the file does not draw its note, so this test could not see it go: "
                             + "page \(app.images["document-page-image"].frame), icon at \(screenPoint(of: spot, app))")

        // Document Tools, once the document has settled: a tap on its toggle
        // straight after opening was lost once (iPhone, 2026-11-23).
        XCTAssertTrue(app.buttons["studio-tool-pen"].waitForExistence(timeout: 15))
        let tools = app.scrollViews["pdf-tools-list"]
        for _ in 0..<3 where !tools.exists {
            app.buttons["editor-panels"].tap()
            _ = tools.waitForExistence(timeout: 5)
        }
        let commentsButton = app.buttons["editor-comments"]
        app.revealInDocumentTools(commentsButton)
        commentsButton.tap()
        let makeEditable = app.buttons["comment-take-in-notes"]
        XCTAssertTrue(makeEditable.waitForExistence(timeout: 15), "Comments does not offer to make the file's notes editable")
        XCTAssertEqual(makeEditable.value as? String, "1")
        snap(app, "older-comments")
        makeEditable.tap()
        XCTAssertTrue(makeEditable.waitForNonExistence(timeout: 10), "the offer stayed after the notes were made editable")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "comment-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the note is not in the page's comments")
        app.buttons["comments-done"].tap()

        let note = app.buttons["placed-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the note is not on the page")
        XCTAssertEqual(note.label, "Note: Check the total")
        let expected = screenPoint(of: spot, app)
        XCTAssertLessThanOrEqual(abs(note.frame.midX - expected.x), 6, "note at \(note.frame), icon at \(expected)")
        XCTAssertLessThanOrEqual(abs(note.frame.midY - expected.y), 6, "note at \(note.frame), icon at \(expected)")
        var page = try await store.page(pageID)
        XCTAssertEqual(page?.pdfNotesTakenIn, true)
        var saved = try await comments(store, pageID) { $0.count == 1 }
        XCTAssertEqual(saved.first?.commentSpot, spot)
        snap(app, "older-editable")

        // Undo: the file's note again, drawn by the file.
        let undo = app.buttons["notebook-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5) && undo.isEnabled, "nothing to undo")
        undo.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10), "Undo left the note on the page")
        saved = try await comments(store, pageID) { $0.isEmpty }
        XCTAssertTrue(saved.isEmpty, "Undo left the note in the library")
        page = try await store.page(pageID)
        XCTAssertEqual(page?.pdfNotesTakenIn, false)
        XCTAssertGreaterThan(iconDrawn(app, atLeast: 21), 20, "after Undo the file's icon is not drawn again")

        // Redo, then the note dragged away leaves plain paper.
        app.buttons["notebook-redo"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 10), "Redo did not bring the note back")
        saved = try await comments(store, pageID) { $0.count == 1 }
        XCTAssertEqual(saved.first?.commentText, "Check the total")
        let shown = app.images["document-page-image"].frame
        let away = CGPoint(x: shown.minX + shown.width * 0.25, y: shown.minY + shown.height * 0.75)
        let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: window.withOffset(CGVector(dx: away.x, dy: away.y)))
        saved = try await comments(store, pageID) { $0.first?.commentSpot != spot }
        XCTAssertNotEqual(saved.first?.commentSpot, spot, "the drag did not move the note")
        snap(app, "older-moved")
        XCTAssertEqual(iconPixels(around: screenPoint(of: spot, app), radius: 10, in: app.screenshot()), 0,
                       "the file's own note icon is still drawn where the note was")
    }
}
