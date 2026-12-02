import CoreGraphics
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
        back.tap()
        back.typeText("The power plant of the cell")
        snap(app, "editor")
        app.buttons["flashcard-save"].tap()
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
}
