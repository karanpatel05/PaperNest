import XCTest
import PaperNestCore
import PaperNestStore

/// Notes placed at a spot, end to end: Comments → Place on Page, a tap on the
/// page, words, Save; the note is on the page where it was tapped, a drag
/// moves it, Move in its editor moves it by a tap, and Remove from Page keeps
/// it as a comment of the whole page. The spot is read back from the library
/// each time. Each test makes its own library. Screenshots:
/// `/tmp/pn-placednote-shots`.
@MainActor final class PlacedNotesUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private struct Seeded {
        let directory: URL
        let store: LibraryStore
        let page: PageID
    }

    /// "Journal": one blank 600 × 800 page.
    private func seed() async throws -> Seeded {
        let directory = URL(fileURLWithPath: "/tmp/papernest-placednote-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let blank = LibraryStore.NewPage(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))
        let journal = try await store.createItem(kind: .notebook, name: "Journal", pages: [blank], assets: [])
        let first = try await store.pages(of: journal.id).first
        return Seeded(directory: directory, store: store, page: try XCTUnwrap(first).id)
    }

    private func launch(_ directory: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Journal", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-placednote-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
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

    /// The notebook open. The launch hook that opens it gives up quietly if
    /// the library is not ready yet (seen once on a freshly booted iPhone),
    /// so a missed open is done the reader's way, from Home.
    private func waitForNotebook(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let pen = app.buttons["studio-tool-pen"]
        if pen.waitForExistence(timeout: 20) { return }
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Journal")).firstMatch
        if row.exists { row.tap() }
        XCTAssertTrue(pen.waitForExistence(timeout: 20), "the notebook did not open", file: file, line: line)
    }

    /// The page as shown now. It moves when the placing bar comes and goes.
    private func shownPage(_ app: XCUIApplication) -> CGRect {
        app.images["document-page-image"].frame
    }

    /// Where a spot is drawn on screen now (blank page: the source scaled).
    private func screenPoint(of spot: CommentSpot, _ app: XCUIApplication) -> CGPoint {
        let page = shownPage(app)
        return CGPoint(x: page.minX + CGFloat(spot.x) / 600 * page.width, y: page.minY + CGFloat(spot.y) / 800 * page.height)
    }

    /// Comments → Place on Page: the sheet goes, and the page waits for the
    /// tap. Returns the page's frame on screen, which the target covers.
    @discardableResult
    private func startPlacing(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        waitForNotebook(app, file: file, line: line)
        let comments = app.buttons["editor-comments"]
        app.revealInDocumentTools(comments, file: file, line: line)
        comments.tap()
        let place = app.buttons["comment-place-new"]
        XCTAssertTrue(place.waitForExistence(timeout: 15), "no Place on Page in Comments", file: file, line: line)
        place.tap()
        XCTAssertTrue(place.waitForNonExistence(timeout: 5), "Comments stayed open", file: file, line: line)
        return waitForTarget(app, file: file, line: line)
    }

    private func waitForTarget(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        XCTAssertTrue(app.descendants(matching: .any)["placed-note-bar"].firstMatch.waitForExistence(timeout: 5), "no placing bar", file: file, line: line)
        let target = app.buttons["placed-note-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 5), "the page is not waiting for the note", file: file, line: line)
        return target.frame
    }

    private func center(_ element: XCUIElement) -> CGPoint {
        let frame = element.frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func assertNear(_ a: CGPoint, _ b: CGPoint, within tolerance: CGFloat, _ message: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(abs(a.x - b.x), tolerance, "\(message): \(a) vs \(b)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(a.y - b.y), tolerance, "\(message): \(a) vs \(b)", file: file, line: line)
    }

    /// The source spot under a point of the page on screen (blank page, not
    /// turned or cropped, so the page is the source scaled).
    private func expectedSpot(_ point: CGPoint, on page: CGRect) -> (x: Double, y: Double) {
        (Double((point.x - page.minX) / page.width * 600), Double((point.y - page.minY) / page.height * 800))
    }

    func testPlaceANoteDragItMoveItAndTakeItOffThePage() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory)
        defer { app.terminate() }

        // Placed by a tap, then written.
        let page = startPlacing(app)
        snap(app, "placing")
        let first = CGPoint(x: page.minX + page.width * 0.3, y: page.minY + page.height * 0.4)
        app.buttons["placed-note-target"].coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        let text = app.textViews["comment-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "the tap did not open the note's editor")
        XCTAssertFalse(app.descendants(matching: .any)["placed-note-bar"].firstMatch.exists, "still waiting after the tap")
        XCTAssertFalse(app.buttons["comment-place"].exists, "a new note offers Move before it exists")
        text.tap()
        text.typeText("Sign here")
        app.buttons["comment-save"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "the editor stayed open")

        var saved = try await comments(seeded.store, seeded.page) { $0.first?.commentSpot != nil }
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.commentText, "Sign here")
        let spot = try XCTUnwrap(saved.first?.commentSpot)
        let wanted = expectedSpot(first, on: page)
        XCTAssertEqual(spot.x, wanted.x, accuracy: 6, "stored spot \(spot) vs \(wanted)")
        XCTAssertEqual(spot.y, wanted.y, accuracy: 6, "stored spot \(spot) vs \(wanted)")
        let ink = try await seeded.store.objects(on: seeded.page).filter { $0.commentText == nil }
        XCTAssertTrue(ink.isEmpty, "the placing tap drew on the page")

        let note = app.buttons["placed-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), "no note on the page")
        XCTAssertEqual(note.label, "Note: Sign here")
        // Drawn at its spot on the page as it is now: the page moved up when
        // the placing bar went.
        assertNear(center(note), screenPoint(of: spot, app), within: 4, "the note is not at its spot")
        snap(app, "placed")

        // Dragged to another spot.
        let shown = shownPage(app)
        let second = CGPoint(x: shown.minX + shown.width * 0.7, y: shown.minY + shown.height * 0.75)
        let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: window.withOffset(CGVector(dx: second.x, dy: second.y)))
        saved = try await comments(seeded.store, seeded.page) { $0.first?.commentSpot != spot }
        let dragged = try XCTUnwrap(saved.first?.commentSpot)
        let draggedWanted = expectedSpot(second, on: shown)
        XCTAssertEqual(dragged.x, draggedWanted.x, accuracy: 12, "dragged spot \(dragged) vs \(draggedWanted)")
        XCTAssertEqual(dragged.y, draggedWanted.y, accuracy: 12, "dragged spot \(dragged) vs \(draggedWanted)")
        XCTAssertEqual(saved.first?.commentText, "Sign here", "the drag changed the words")
        let afterDrag = try await seeded.store.objects(on: seeded.page).filter { $0.commentText == nil }
        XCTAssertTrue(afterDrag.isEmpty, "the drag drew on the page")
        assertNear(center(note), screenPoint(of: dragged, app), within: 4, "the note is not at its new spot")
        snap(app, "dragged")

        // Move, from its editor: the next tap says where.
        note.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5), "a tap on the note did not open it")
        XCTAssertEqual(text.value as? String, "Sign here")
        let move = app.buttons["comment-place"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        XCTAssertEqual(move.label, "Move on Page")
        move.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "the editor stayed open")
        let placing = waitForTarget(app)
        let third = CGPoint(x: placing.minX + placing.width * 0.2, y: placing.minY + placing.height * 0.15)
        app.buttons["placed-note-target"].coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.15)).tap()
        saved = try await comments(seeded.store, seeded.page) { $0.first?.commentSpot != dragged }
        let moved = try XCTUnwrap(saved.first?.commentSpot)
        let movedWanted = expectedSpot(third, on: placing)
        XCTAssertEqual(moved.x, movedWanted.x, accuracy: 6, "moved spot \(moved) vs \(movedWanted)")
        XCTAssertEqual(moved.y, movedWanted.y, accuracy: 6, "moved spot \(moved) vs \(movedWanted)")
        XCTAssertTrue(app.descendants(matching: .any)["placed-note-bar"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(text.waitForNonExistence(timeout: 2), "a move opened the editor")

        // Remove from Page: off the page, still a comment of the page.
        note.tap()
        let unpin = app.buttons["comment-unpin"]
        XCTAssertTrue(unpin.waitForExistence(timeout: 5))
        unpin.tap()
        saved = try await comments(seeded.store, seeded.page) { $0.first?.commentSpot == nil }
        XCTAssertEqual(saved.count, 1)
        XCTAssertNil(saved.first?.commentSpot)
        XCTAssertEqual(saved.first?.commentText, "Sign here")
        XCTAssertTrue(note.waitForNonExistence(timeout: 5), "the note is still on the page")
    }

    /// Cancel ends the wait and saves nothing; the comment list shows a
    /// placed note with its pin.
    func testCancelPlacingSavesNothing() async throws {
        let seeded = try await seed()
        _ = try await seeded.store.setPageComment(on: seeded.page, replacing: nil, text: "Pinned", spot: CommentSpot(x: 300, y: 200))
        let app = launch(seeded.directory)
        defer { app.terminate() }
        waitForNotebook(app)
        XCTAssertTrue(app.buttons["placed-note"].waitForExistence(timeout: 10), "a stored note is not on the page")

        startPlacing(app)
        app.buttons["placed-note-cancel"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["placed-note-bar"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["placed-note-target"].exists)
        let after = try await seeded.store.objects(on: seeded.page)
        XCTAssertEqual(after.count, 1, "Cancel saved or drew something")
    }

    /// From the list, two sheets deep: Comments → the comment → Place on
    /// Page. Both sheets go, and the next tap pins it there.
    func testPlaceAWholePageCommentFromTheList() async throws {
        let seeded = try await seed()
        _ = try await seeded.store.setPageComment(on: seeded.page, replacing: nil, text: "About the page")
        let app = launch(seeded.directory)
        defer { app.terminate() }
        waitForNotebook(app)
        let commentsTool = app.buttons["editor-comments"]
        app.revealInDocumentTools(commentsTool)
        commentsTool.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "comment-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        let place = app.buttons["comment-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 15))
        XCTAssertEqual(place.label, "Place on Page")
        // Typed and not saved: held back until saved.
        let text = app.textViews["comment-text"]
        text.tap()
        text.typeText(" now")
        XCTAssertFalse(place.isEnabled, "Place on Page would drop the unsaved words")
        app.buttons["comment-cancel"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssertTrue(place.waitForExistence(timeout: 15))
        XCTAssertTrue(place.isEnabled)
        place.tap()
        let page = waitForTarget(app)
        XCTAssertFalse(app.buttons["comment-place-new"].exists, "Comments stayed over the waiting page")
        XCTAssertFalse(text.exists, "the editor stayed over the waiting page")
        snap(app, "from-list")
        app.buttons["placed-note-target"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let saved = try await comments(seeded.store, seeded.page) { $0.first?.commentSpot != nil }
        let spot = try XCTUnwrap(saved.first?.commentSpot)
        let wanted = expectedSpot(CGPoint(x: page.midX, y: page.midY), on: page)
        XCTAssertEqual(spot.x, wanted.x, accuracy: 6)
        XCTAssertEqual(spot.y, wanted.y, accuracy: 6)
        XCTAssertEqual(saved.first?.commentText, "About the page")
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(app.buttons["placed-note"].waitForExistence(timeout: 15), "no note on the page")
    }

    /// The placing bar on a phone in French and Spanish: the whole hint and
    /// Cancel in reach.
    func testThePlacingBarInFrenchAndSpanish() async throws {
        for language in ["fr", "es"] {
            let seeded = try await seed()
            let app = launch(seeded.directory, language: language)
            startPlacing(app)
            let bar = app.descendants(matching: .any)["placed-note-bar"].firstMatch
            let cancel = app.buttons["placed-note-cancel"]
            XCTAssertTrue(cancel.isHittable, "\(language): Cancel out of reach")
            XCTAssertLessThanOrEqual(bar.frame.maxX, app.windows.firstMatch.frame.maxX + 1, "\(language): bar wider than the screen")
            let hint = language == "fr" ? "Touchez la page à l’endroit où placer la note." : "Toca la página donde va la nota."
            XCTAssertTrue(app.staticTexts[hint].exists, "\(language): hint missing")
            snap(app, "bar-\(language)")
            cancel.tap()
            app.terminate()
        }
    }
}
