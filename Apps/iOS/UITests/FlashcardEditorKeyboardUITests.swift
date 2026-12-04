import CoreGraphics
import XCTest
import PaperTackCore
import PaperTackStore

/// The card editor with the keyboard up: a question typed on the front of a
/// card made from a drawing, then the picture moved to the back without
/// putting the keyboard away. "On the Back" is the editor's last rows but
/// one, under the keyboard on an iPhone; dragging the form brings it into
/// sight, clear of the keyboard, and it takes the tap.
///
/// Reported as a bug on 2026-12-04 (the form "could not lift it above the
/// keyboard"). Measured on iPhone 17 Pro: the form does make room for the
/// keyboard (its bottom safe area goes from 34 to 335 points), and a drag
/// in its visible part scrolls On the Back from y 728 to 438, above the
/// keyboard at 583. What did not scroll it was XCUITest's `swipeUp()` on
/// the form's element, five times, which is what the report rested on. So
/// this drags by coordinates, inside the part of the form above the keyboard.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class FlashcardEditorKeyboardUITests: XCTestCase {
    private static let blue = RGBAColor(red: 0.1, green: 0.15, blue: 0.55)

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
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

    private func press(_ element: XCUIElement) {
        if element.isHittable { element.tap() } else { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    /// Where `control` comes to rest (the same frame twice in a row).
    private func settledFrame(of control: XCUIElement) -> CGRect? {
        var last: CGRect?
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if control.exists {
                let now = control.frame
                if now == last { return now }
                last = now
            }
            usleep(400_000)
        }
        return nil
    }

    func testOnTheBackComesAboveTheKeyboard() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-card-keyboard-\(UUID())")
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

        // Lasso → Select All → ⋯ → Make Flashcard….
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
        XCTAssertTrue(wait(60) { !self.element("flashcard-reading", in: app).exists }, "the reading did not end")

        // The question typed: the keyboard is up and stays up.
        // The sheet can still be settling: tap again until the keyboard is up.
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<3 where !keyboard.exists {
            _ = settledFrame(of: front)
            front.tap()
            _ = keyboard.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(keyboard.exists, "no keyboard for the front")
        front.typeText("Label this")

        // "On the Back" brought into sight the way a person would: the form
        // dragged up from just above the keyboard, a few times at most.
        let toBack = element("flashcard-picture-back", in: app)
        XCTAssertTrue(toBack.waitForExistence(timeout: 5), "no On the Back row")
        let form = app.collectionViews.containing(.textField, identifier: "flashcard-front").firstMatch
        var clear = false
        var seen = CGRect.zero
        for _ in 0..<5 {
            guard keyboard.exists else { break }
            seen = settledFrame(of: toBack) ?? toBack.frame
            if seen.height > 0, seen.maxY <= keyboard.frame.minY - 4, toBack.isHittable {
                clear = true
                break
            }
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: app.frame.midX, dy: keyboard.frame.minY - 60))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -260)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(keyboard.exists, "the keyboard went away; the test needs it up")
        XCTAssertTrue(clear, "On the Back stayed under the keyboard: at \(seen), keyboard from \(keyboard.frame.minY), editor \(form.frame)")
        guard clear else { return }
        toBack.tap()
        XCTAssertTrue(wait(5) { picture.value as? String == "Back" }, "picture: \(picture.value ?? "")")

        let save = app.buttons["flashcard-save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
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
        XCTAssertEqual(card.picture?.side, .back, "the picture is not on the back")
    }
}
