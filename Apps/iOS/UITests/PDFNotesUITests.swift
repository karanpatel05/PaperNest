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

    /// Yellow pixels — the file's note icon is a yellow square — in a box
    /// `radius` points around `point` of the screen.
    private func yellowPixels(around point: CGPoint, radius: CGFloat, in screenshot: XCUIScreenshot) -> Int {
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
                if pixels[i] > 200, pixels[i + 1] > 180, pixels[i + 2] < 110 { count += 1 }
            }
        }
        return count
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

        // One note, the reply in it, where the file's icon sat.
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
        XCTAssertEqual(saved.first?.commentText, "Check the total\n\nBen: Agreed, fixed it")
        XCTAssertEqual(saved.first?.commentSpot, spot)

        // Editable: the words are PaperNest's now.
        note.tap()
        let text = app.textViews["comment-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "a tap on the note did not open it")
        XCTAssertEqual(text.value as? String, "Check the total\n\nBen: Agreed, fixed it")
        text.tap()
        text.typeText(" Checked")
        app.buttons["comment-save"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "the editor stayed open")
        saved = try await comments(store, page.id) { $0.first?.commentText?.contains("Checked") == true }
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved.first?.commentText?.contains("Checked") == true, "the edit was not saved: \(String(describing: saved.first?.commentText))")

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
        XCTAssertEqual(yellowPixels(around: left, radius: 10, in: screenshot), 0,
                       "the file's own note icon is still drawn where the note was")
        let marks = try await store.objects(on: page.id)
        XCTAssertTrue(marks.allSatisfy { $0.commentText != nil }, "the drag drew on the page")
    }
}
