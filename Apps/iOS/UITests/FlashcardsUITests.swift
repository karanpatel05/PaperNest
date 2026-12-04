import CoreGraphics
import ImageIO
import XCTest
import PaperTackCore
import PaperTackStore

/// Flashcards from the title menu: a card made and saved, studied (front,
/// Show Answer, back, Good), then nothing due, and the answer in the library.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class FlashcardsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pt-flashcards-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Waits up to `seconds` for `condition`, stopping as soon as it holds.
    @discardableResult
    private func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            usleep(250_000)
        }
        return true
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Taps a control of the card editor once its sheet has stopped moving and
    /// the control is clear of the keyboard. On a headless iPad the keyboard
    /// switches between its suggestion bar and the docked keyboard while a test
    /// types, and the editor's sheet moves about 220 points with it: a tap aimed
    /// at where Save was landed elsewhere, and "On the Back" sat under the
    /// docked keyboard, which XCTest still calls hittable (TEST_MATRIX, QA,
    /// 2026-12-03). The frame is read afresh until it is the same twice; a
    /// control under the keyboard is scrolled above it first.
    private func tapSettled(_ control: XCUIElement, in app: XCUIApplication,
                            file: StaticString = #filePath, line: UInt = #line) {
        let form = app.collectionViews.containing(.textField, identifier: "flashcard-front").firstMatch
        for _ in 0..<4 {
            var frame: CGRect?
            var last: CGRect?
            let deadline = Date().addingTimeInterval(8)
            while frame == nil, Date() < deadline {
                if control.exists {
                    let now = control.frame
                    if now == last { frame = now } else { last = now }
                }
                usleep(400_000)
            }
            guard let frame else { break }
            let keyboard = app.keyboards.firstMatch
            let keyboardTop = keyboard.exists ? keyboard.frame.minY : .greatestFiniteMagnitude
            if frame.maxY <= keyboardTop - 4, control.isHittable {
                control.tap()
                return
            }
            if form.exists { form.swipeUp(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        let keyboard = app.keyboards.firstMatch
        XCTFail("\(control) did not come to rest in sight and clear of the keyboard: at \(control.frame), "
                + "keyboard \(keyboard.exists ? keyboard.frame : .zero), editor \(form.exists ? form.frame : .zero)",
                file: file, line: line)
    }

    /// The navigation bar's Back, named for the screen it goes back to
    /// ("Back" when that screen has no title). Not the bar's first button:
    /// on an iPad that can be the sidebar's.
    private func tapBack(_ app: XCUIApplication, to title: String, file: StaticString = #filePath, line: UInt = #line) {
        let back = app.navigationBars.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no Back to \(title)", file: file, line: line)
        back.tap()
    }

    private func openFlashcards(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Biology")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no title menu", file: file, line: line)
        title.tap()
        let entry = app.buttons["Flashcards…"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "no Flashcards… in the title menu", file: file, line: line)
        entry.tap()
        XCTAssertTrue(app.navigationBars["Flashcards"].waitForExistence(timeout: 10), "no Flashcards sheet", file: file, line: line)
    }

    func testMakeACardStudyItAndNothingIsDue() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-flashcards-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let item: PaperTackCore.LibraryItem
        do {
            let store = try LibraryStore(directory: directory)
            item = try await store.createItem(kind: .notebook, name: "Biology", pages: [
                .init(sourceSize: CGSize(width: 612, height: 792), content: .template(.lined)),
            ], assets: [])
        }
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Biology", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "the notebook did not open")

        openFlashcards(app)
        XCTAssertTrue(element("flashcards-empty", in: app).waitForExistence(timeout: 5), "no empty state")
        XCTAssertTrue(app.staticTexts["No Flashcards"].exists, "the empty state does not say so")
        // New Card in the toolbar, there with or without cards.
        app.buttons["flashcards-new"].tap()
        let front = app.textFields.matching(identifier: "flashcard-front").firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 5), "no card editor")
        front.tap()
        front.typeText("Mitochondria")
        let back = app.textFields.matching(identifier: "flashcard-back").firstMatch
        tapSettled(back, in: app)
        back.typeText("The power plant of the cell")
        snap(app, "editor")
        tapSettled(app.buttons["flashcard-save"], in: app)
        let row = element("flashcard-0", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the card is not listed")
        XCTAssertTrue(wait(5) { self.element("flashcards-summary", in: app).label.contains("New: 1") },
                      "summary: \(element("flashcards-summary", in: app).label)")

        // Study: the front, then the back, then Good.
        element("flashcards-study", in: app).tap()
        let card = element("flashcard-card", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no card to study")
        XCTAssertEqual(card.value as? String, "Front")
        XCTAssertFalse(element("flashcard-answer", in: app).exists, "the answer shows before it is asked for")
        element("flashcard-show-answer", in: app).tap()
        XCTAssertTrue(element("flashcard-answer", in: app).waitForExistence(timeout: 5), "no answer")
        XCTAssertTrue(wait(5) { self.element("flashcard-card", in: app).value as? String == "Back" })
        let good = element("flashcard-grade-good", in: app)
        XCTAssertTrue(good.label.contains("Good"), good.label)
        snap(app, "answer")
        good.tap()
        XCTAssertTrue(element("flashcards-finished", in: app).waitForExistence(timeout: 10), "the sitting did not end")
        snap(app, "finished")

        // In the library: one answer, two days to wait, its words as typed.
        let store = try LibraryStore(directory: directory)
        var saved: [Flashcard] = []
        for _ in 0..<20 {
            saved = try await store.flashcards(of: item.id)
            if saved.first?.schedule.reviews == 1 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertEqual(saved.map(\.front), ["Mitochondria"])
        XCTAssertEqual(saved.first?.schedule.reviews, 1)
        XCTAssertEqual(saved.first?.schedule.intervalDays, 2)

        // Back on the list: nothing due today, nothing new.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(wait(10) { self.element("flashcards-summary", in: app).label.contains("Due today: 0 · New: 0") },
                      "summary: \(element("flashcards-summary", in: app).label)")
        XCTAssertFalse(element("flashcards-study", in: app).isEnabled, "Study offered with nothing to study")
    }

    // MARK: - Make Flashcard from a lasso selection

    private static let blue = RGBAColor(red: 0.1, green: 0.15, blue: 0.55)

    private static func letters(_ text: String) -> String {
        text.folding(options: .diacriticInsensitive, locale: nil).lowercased().filter(\.isLetter)
    }

    /// Taps `element`, at its position when XCTest calls it covered.
    private func press(_ element: XCUIElement) {
        if element.isHittable { element.tap() } else { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    /// Lasso → Select All → ⋯ → Make Flashcard…: a typed question and the
    /// word "hello" written below it (synthetic print, `SyntheticHandwriting`,
    /// read on the device) are the new card's front, top to bottom, with a
    /// note to check the words read. The back typed and saved: the card is in
    /// the library, the page is as it was and the selection still there.
    func testMakeACardFromTheLassoSelection() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-flashcards-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let item: PaperTackCore.LibraryItem
        let pageID: PageID
        let strokes: Int
        do {
            let store = try LibraryStore(directory: directory)
            item = try await store.createItem(kind: .notebook, name: "Biology", pages: [
                .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
            ], assets: [])
            pageID = try await store.pages(of: item.id)[0].id
            try await store.saveObject(PageObject(
                pageID: pageID, zKey: "K000",
                payload: .text(TextBox(frame: CGRect(x: 120, y: 150, width: 320, height: 44), text: "What is ATP?", fontSize: 24)),
                modifiedAt: Date(timeIntervalSince1970: 1_700_000_000)))
            let paths = try SyntheticHandwriting.strokes("hello", origin: CGPoint(x: 120, y: 260), size: 26)
            for (index, path) in paths.enumerated() {
                try await store.saveObject(PageObject(
                    pageID: pageID, zKey: String(format: "K%03d", index + 1),
                    payload: .ink(InkStroke(tool: .pen, color: Self.blue, width: 3,
                                            points: path.map { InkPoint(x: $0.x, y: $0.y) })),
                    modifiedAt: Date(timeIntervalSince1970: 1_700_000_000)))
            }
            strokes = paths.count
        }
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Biology", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        // A notebook opens with Select in hand: the Lasso's first tap picks
        // it up, the second opens its panel (as in HandwritingUITests).
        let lasso = app.buttons["studio-tool-lasso"]
        XCTAssertTrue(lasso.waitForExistence(timeout: 30), "the notebook did not open")
        lasso.tap()
        let selectAll = app.buttons["studio-lasso-select-all"]
        if !selectAll.waitForExistence(timeout: 5) { lasso.tap() }
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5), "the Lasso's panel did not open")
        // On an iPhone Select All is below the panel's fold (TEST_MATRIX,
        // 2026-11-23): scrolled to first, as HandwritingUITests does.
        let panel = app.scrollViews.containing(NSPredicate(format: "identifier == %@", "studio-lasso-select-all")).firstMatch
        wait(20) {
            if selectAll.isHittable || !panel.exists { return true }
            panel.swipeUp(velocity: .slow)
            return false
        }
        press(selectAll)
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), "no selection bar")
        press(more)
        let make = app.buttons["Make Flashcard…"]
        XCTAssertTrue(make.waitForExistence(timeout: 5), "Make Flashcard… is not in the selection menu")
        make.tap()

        let front = app.textFields.matching(identifier: "flashcard-front").firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 10), "no card editor")
        XCTAssertTrue((front.value as? String ?? "").hasPrefix("What is ATP?"), "the typed words are not there at once: \(front.value ?? "")")
        // The reading ends with a note either way: the words to check, or none
        // read. Which one is Vision's: on the iOS 27.0 simulator it reads
        // nothing from this synthetic print (TEST_MATRIX, 2026-11-23), so
        // the words are asserted only where it reads them.
        let note = element("flashcard-note", in: app)
        XCTAssertTrue(wait(60) { !self.element("flashcard-reading", in: app).exists && note.exists },
                      "the reading did not end with a note")
        let lines = (front.value as? String ?? "").components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "What is ATP?", "the typed words first: \(lines)")
        if note.label.contains("Check them") {
            XCTAssertEqual(lines.count, 2, "\(lines)")
            XCTAssertEqual(Self.letters(lines.last ?? ""), "hello", "the handwriting below them: \(lines)")
            print("FLASHCARD-READING: read \(lines)")
        } else {
            XCTAssertTrue(note.label.contains("No words could be read"), "note: \(note.label)")
            XCTAssertEqual(lines, ["What is ATP?"], "nothing read, the typed words alone")
            print("FLASHCARD-READING: nothing read")
        }
        snap(app, "selection-editor")

        let back = app.textFields.matching(identifier: "flashcard-back").firstMatch
        tapSettled(back, in: app)
        back.typeText("Energy")
        let expectedFront = front.value as? String ?? ""
        tapSettled(app.buttons["flashcard-save"], in: app)
        // Said for 2.5 s once the editor has closed: looked for at once.
        XCTAssertTrue(element("selection-flashcard-added", in: app).waitForExistence(timeout: 10), "nothing said the card was added")
        XCTAssertFalse(front.exists, "the editor did not close")
        snap(app, "selection-added")
        XCTAssertTrue(app.buttons["selection-more"].exists, "the selection was let go")

        let store = try LibraryStore(directory: directory)
        var saved: [Flashcard] = []
        for _ in 0..<20 {
            saved = try await store.flashcards(of: item.id)
            if !saved.isEmpty { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertEqual(saved.map(\.front), [expectedFront])
        XCTAssertEqual(saved.map(\.back), ["Energy"])
        let objects = try await store.objects(on: pageID)
        XCTAssertEqual(objects.count, strokes + 1, "the page changed: \(objects.count) objects")
    }

    /// A drawing (a scribble, no words) lassoed: Make Flashcard… puts its
    /// picture on the front; moved to the back, a question typed, saved. In
    /// the library the card has the picture on its back, a PNG of the
    /// drawing; studied, the front has no picture and the back shows it.
    func testAPictureOfADrawingGoesOnTheCard() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-flashcards-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let item: PaperTackCore.LibraryItem
        do {
            let store = try LibraryStore(directory: directory)
            item = try await store.createItem(kind: .notebook, name: "Biology", pages: [
                .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
            ], assets: [])
            let pageID = try await store.pages(of: item.id)[0].id
            var wobble = SyntheticHandwriting.Wobble(seed: 11)
            for index in 0..<5 {
                let path = (0..<40).map { i in CGPoint(x: 180 + Double(i) * 4 + wobble.next(20), y: 260 + wobble.next(60)) }
                try await store.saveObject(PageObject(
                    pageID: pageID, zKey: String(format: "K%03d", index),
                    payload: .ink(InkStroke(tool: .pen, color: Self.blue, width: 3,
                                            points: path.map { InkPoint(x: $0.x, y: $0.y) })),
                    modifiedAt: Date(timeIntervalSince1970: 1_700_000_000)))
            }
        }
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Biology", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        let lasso = app.buttons["studio-tool-lasso"]
        XCTAssertTrue(lasso.waitForExistence(timeout: 30), "the notebook did not open")
        lasso.tap()
        let selectAll = app.buttons["studio-lasso-select-all"]
        if !selectAll.waitForExistence(timeout: 5) { lasso.tap() }
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5), "the Lasso's panel did not open")
        let panel = app.scrollViews.containing(NSPredicate(format: "identifier == %@", "studio-lasso-select-all")).firstMatch
        wait(20) {
            if selectAll.isHittable || !panel.exists { return true }
            panel.swipeUp(velocity: .slow)
            return false
        }
        press(selectAll)
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), "no selection bar")
        press(more)
        let make = app.buttons["Make Flashcard…"]
        XCTAssertTrue(make.waitForExistence(timeout: 5), "Make Flashcard… is not in the selection menu")
        make.tap()

        let front = app.textFields.matching(identifier: "flashcard-front").firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 15), "no card editor")
        let picture = element("flashcard-picture", in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: 10), "no picture of the drawing in the editor")
        XCTAssertEqual(picture.value as? String, "Front", "the picture starts on the front")
        // The scribble is pen ink, so it is read too; wait for that to end.
        XCTAssertTrue(wait(60) { !self.element("flashcard-reading", in: app).exists }, "the reading did not end")
        // The picture is moved before the question is typed. With the keyboard
        // up, "On the Back" sat under it, and on an iPhone four swipes of the
        // form did not bring it above the keyboard (row at y 728–780, keyboard
        // from 583; 2026-12-04).
        let toBack = element("flashcard-picture-back", in: app)
        tapSettled(toBack, in: app)
        XCTAssertTrue(wait(5) { picture.value as? String == "Back" }, "picture: \(picture.value ?? "")")
        tapSettled(front, in: app)
        front.typeText("Label this")
        snap(app, "picture-editor")
        tapSettled(app.buttons["flashcard-save"], in: app)
        XCTAssertTrue(element("selection-flashcard-added", in: app).waitForExistence(timeout: 10), "nothing said the card was added")

        let store = try LibraryStore(directory: directory)
        var saved: [Flashcard] = []
        for _ in 0..<20 {
            saved = try await store.flashcards(of: item.id)
            if !saved.isEmpty { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        let card = try XCTUnwrap(saved.first)
        XCTAssertTrue(card.front.hasPrefix("Label this"), card.front)
        let kept = try XCTUnwrap(card.picture, "the card has no picture")
        XCTAssertEqual(kept.side, .back)
        let url = try await store.flashcardPictureURL(kept)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), "not an image")
        let drawn = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertGreaterThan(drawn.width, 100, "the drawing, four pixels to a point")

        // Studied: no picture with the front; the back shows it.
        app.buttons["selection-clear"].tap()
        openFlashcards(app)
        element("flashcards-study", in: app).tap()
        XCTAssertTrue(element("flashcard-card", in: app).waitForExistence(timeout: 10), "no card to study")
        XCTAssertFalse(element("flashcard-study-picture-front", in: app).exists)
        XCTAssertFalse(element("flashcard-study-picture-back", in: app).exists, "the back's picture shows before the answer")
        element("flashcard-show-answer", in: app).tap()
        XCTAssertTrue(element("flashcard-study-picture-back", in: app).waitForExistence(timeout: 5), "the picture is not on the back")
        snap(app, "picture-study")
    }

    /// The library's Flashcards from Home: two notebooks' cards, one due
    /// (answered five days ago) and one new. Home's card says so and opens
    /// the place (the iPad's sidebar row lit); it lists both decks; Study
    /// All takes the due card first, then the new one, each answer saved in
    /// its own notebook; after it nothing is due, there and on Home. A deck
    /// opens to its own cards.
    func testTheLibrarysFlashcardsFromHome() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-flashcards-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let biology: PaperTackCore.LibraryItem, art: PaperTackCore.LibraryItem
        do {
            let fiveDaysAgo = Date().addingTimeInterval(-5 * 86_400)
            let store = try LibraryStore(directory: directory, now: { fiveDaysAgo })
            let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 612, height: 792), content: .template(.lined))]
            biology = try await store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
            art = try await store.createItem(kind: .notebook, name: "Art", pages: page, assets: [])
            let cell = try await store.addFlashcard(front: "Cell", back: "Unit of life", to: biology.id)
            try await store.reviewFlashcard(cell.id, of: biology.id, grade: .good)
            _ = try await store.addFlashcard(front: "Line", back: "A point moving", to: art.id)
        }
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        let home = element("home-flashcards", in: app)
        XCTAssertTrue(home.waitForExistence(timeout: 30), "no Flashcards card on Home")
        XCTAssertEqual(home.value as? String, "Due today: 1 · New: 1")
        wait(10) {
            if home.isHittable { return true }
            app.swipeUp()
            return false
        }
        snap(app, "library-home")
        home.tap()

        let summary = element("library-flashcards-summary", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "no library Flashcards")
        if isPad {
            XCTAssertTrue(app.cells.containing(.any, identifier: "sidebar-flashcards").firstMatch.isSelected,
                          "Home's card opened Flashcards without lighting its sidebar row")
        }
        XCTAssertTrue(summary.label.contains("Due today: 1 · New: 1"), summary.label)
        XCTAssertTrue(element("library-flashcards-deck-0", in: app).label.hasPrefix("Art"), element("library-flashcards-deck-0", in: app).label)
        XCTAssertTrue(element("library-flashcards-deck-1", in: app).label.hasPrefix("Biology"))
        snap(app, "library-place")

        // Study All: the due card first, then the new one.
        element("library-flashcards-study", in: app).tap()
        for (front, position) in [("Cell", "Card 1 of 2"), ("Line", "Card 2 of 2")] {
            let progress = element("flashcard-progress", in: app)
            XCTAssertTrue(wait(10) { progress.exists && progress.label == position }, "progress: \(progress.label)")
            XCTAssertTrue(app.staticTexts[front].exists, "\(front) is not the card shown")
            element("flashcard-show-answer", in: app).tap()
            let good = element("flashcard-grade-good", in: app)
            XCTAssertTrue(good.waitForExistence(timeout: 5))
            good.tap()
        }
        XCTAssertTrue(element("flashcards-finished", in: app).waitForExistence(timeout: 10), "the sitting did not end")
        tapBack(app, to: "Flashcards")
        XCTAssertTrue(wait(10) { self.element("library-flashcards-summary", in: app).label.contains("Due today: 0 · New: 0") },
                      "summary: \(element("library-flashcards-summary", in: app).label)")
        XCTAssertFalse(element("library-flashcards-study", in: app).isEnabled)

        // A deck opens to its own cards.
        element("library-flashcards-deck-1", in: app).tap()
        XCTAssertTrue(element("flashcard-0", in: app).waitForExistence(timeout: 10), "Biology's deck did not open")
        XCTAssertFalse(element("flashcard-1", in: app).exists, "only Biology's card")
        app.buttons["flashcards-done"].tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        if isPad {
            app.cells.containing(.any, identifier: "sidebar-home").firstMatch.tap()
        } else {
            app.buttons["home-tab"].tap()
        }
        XCTAssertTrue(wait(10) { self.element("home-flashcards", in: app).value as? String == "Due today: 0 · New: 0" },
                      "Home: \(element("home-flashcards", in: app).value ?? "")")

        let store = try LibraryStore(directory: directory)
        let biologyReviews = try await store.flashcards(of: biology.id).first?.schedule.reviews
        let artReviews = try await store.flashcards(of: art.id).first?.schedule.reviews
        XCTAssertEqual(biologyReviews, 2, "answered in Biology")
        XCTAssertEqual(artReviews, 1, "answered in Art")
    }

    /// Flashcards is a place of its own: the iPad's sidebar row, a row on
    /// the phone's Files tab. It is there with no cards, saying how to make
    /// them. With a card it shows it, its row (iPad) or Files (phone) lit;
    /// a sitting begun there gives way when another place is chosen, or (on
    /// iPad) when Flashcards is chosen again, and coming back shows the
    /// place, not the sitting. On a phone Back leaves it for Files, still lit.
    func testFlashcardsInTheNavigation() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-flashcards-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let biology: PaperTackCore.LibraryItem
        do {
            let store = try LibraryStore(directory: directory)
            let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 612, height: 792), content: .template(.lined))]
            biology = try await store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        }
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }

        /// The row that opens Flashcards: the sidebar's, or the Files tab's.
        func openFlashcardsPlace() -> XCUIElement {
            if isPad {
                let row = app.cells.containing(.any, identifier: "sidebar-flashcards").firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 30), "no Flashcards row in the sidebar")
                row.tap()
                return row
            }
            let files = app.buttons["home-files"]
            XCTAssertTrue(files.waitForExistence(timeout: 30), "no Files tab")
            files.tap()
            // The row's cell: the first element with the identifier is its
            // glyph, which a tap cannot reach.
            let row = app.cells.containing(.any, identifier: "files-flashcards").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "no Flashcards row on the Files tab")
            row.tap()
            return row
        }

        // No cards: the row is there all the same, and the place says how to make them.
        _ = openFlashcardsPlace()
        XCTAssertTrue(element("library-flashcards-empty", in: app).waitForExistence(timeout: 10), "no empty state")
        XCTAssertFalse(element("library-flashcards-summary", in: app).exists)
        snap(app, "nav-empty")
        app.terminate()

        do {
            let store = try LibraryStore(directory: directory)
            _ = try await store.addFlashcard(front: "Cell", back: "Unit of life", to: biology.id)
        }
        app.launch()
        let row = openFlashcardsPlace()
        let summary = element("library-flashcards-summary", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "no library Flashcards")
        XCTAssertTrue(summary.label.contains("Due today: 0 · New: 1"), summary.label)
        if isPad {
            XCTAssertTrue(row.isSelected, "the Flashcards row is not lit")
        } else {
            XCTAssertTrue(app.buttons["home-files"].isSelected, "Files is not lit under Flashcards")
        }
        snap(app, "nav-place")

        // A sitting begun here.
        element("library-flashcards-study", in: app).tap()
        let card = element("flashcard-card", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no card to study")
        element("flashcard-show-answer", in: app).tap()
        let good = element("flashcard-grade-good", in: app)
        XCTAssertTrue(good.waitForExistence(timeout: 5))
        XCTAssertTrue(good.isHittable, "the grades are covered")
        snap(app, "nav-studying")

        // iPad: the row chosen again mid-sitting goes back to the place's
        // top, as Home and the lists do; then a sitting is begun again.
        if isPad {
            row.tap()
            XCTAssertTrue(summary.waitForExistence(timeout: 10), "choosing Flashcards again did not show the place")
            XCTAssertTrue(wait(5) { !card.exists }, "the sitting stayed when Flashcards was chosen again")
            element("library-flashcards-study", in: app).tap()
            XCTAssertTrue(card.waitForExistence(timeout: 10), "no card to study the second time")
        }

        // Another place chosen: the sitting and the place give way.
        if isPad {
            app.cells.containing(.any, identifier: "sidebar-home").firstMatch.tap()
        } else {
            app.buttons["home-tab"].tap()
        }
        let homeCard = element("home-flashcards", in: app)
        XCTAssertTrue(homeCard.waitForExistence(timeout: 10), "Home did not come back")
        XCTAssertTrue(wait(5) { !card.exists }, "the sitting is still on show")
        if isPad {
            XCTAssertFalse(row.isSelected, "the Flashcards row is still lit on Home")
        } else {
            XCTAssertTrue(app.buttons["home-tab"].isSelected)
        }

        // Back to it: the place, not the sitting.
        let again = openFlashcardsPlace()
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "no library Flashcards the second time")
        XCTAssertFalse(card.exists, "the sitting came back with the place")
        if isPad {
            XCTAssertTrue(again.isSelected)
        } else {
            // Back: the Files tab, still lit, with its Flashcards row.
            tapBack(app, to: "Back")
            XCTAssertTrue(element("files-title", in: app).waitForExistence(timeout: 10), "Back did not lead to Files")
            XCTAssertTrue(wait(5) { !summary.exists }, "Flashcards is still on show")
            XCTAssertTrue(app.buttons["home-files"].isSelected)
            XCTAssertTrue(element("files-flashcards", in: app).exists)
        }
    }
}
