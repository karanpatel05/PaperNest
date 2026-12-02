import XCTest
import PaperTackCore
import PaperTackStore

/// A folder of recordings played as a list, end to end on the Simulator:
/// the order shown, Previous and Next, repeat and shuffle, on to the next at
/// the end of one, and a transcript's typing kept with its own recording.
/// The lock screen's buttons cannot be pressed from here (`NowPlayingTests`
/// drives them on the Mac). Run on a simulator no other session is testing
/// on. Screenshots: `/tmp/pn-playlist-shots`.
@MainActor final class PlaylistUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private let talks = ["Alpha talk", "Bravo talk", "Charlie talk"]

    private let alphaWords = Transcript(locale: "en_US", lines: [
        TranscriptLine(start: 0, end: 1, text: "Alpha opens the meeting."),
        TranscriptLine(start: 1, end: 2, text: "Alpha closes it."),
    ])
    private let bravoWords = Transcript(locale: "en_US", lines: [
        TranscriptLine(start: 0, end: 1, text: "Bravo reads the minutes."),
        TranscriptLine(start: 1, end: 2, text: "Bravo signs them."),
    ])

    /// A folder "Talks" with three short recordings and a text file, and one
    /// more recording outside it. Alpha and Bravo have transcripts.
    private func seed() async throws -> (URL, [String: ItemID]) {
        let base = URL(fileURLWithPath: "/tmp/papertack-playlist-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        var ids: [String: ItemID] = [:]
        for name in talks + ["Outside talk"] {
            let source = base.appendingPathComponent("\(name).m4a")
            try await SyntheticDocuments.taggedAudio(seconds: 3, title: name).write(to: source)
            let staged = try store.assets.store(contentsOf: source, kind: .file, originalFilename: "\(name).m4a")
            ids[name] = try await store.createFileItem(named: name, asset: staged, uti: "com.apple.m4a-audio",
                                                       originalFilename: "\(name).m4a").id
        }
        let notes = base.appendingPathComponent("Notes.txt")
        try Data("Not a recording.".utf8).write(to: notes)
        let stagedNotes = try store.assets.store(contentsOf: notes, kind: .file, originalFilename: "Notes.txt")
        ids["Notes"] = try await store.createFileItem(named: "Notes", asset: stagedNotes, uti: "public.plain-text",
                                                      originalFilename: "Notes.txt").id
        let folder = try await store.createFolder(named: "Talks")
        try await store.move(talks.compactMap { ids[$0] } + [ids["Notes"]!], to: folder.id)
        try await store.saveTranscript(alphaWords, for: ids["Alpha talk"]!)
        try await store.saveTranscript(bravoWords, for: ids["Bravo talk"]!)
        return (library, ids)
    }

    private func launch(_ library: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-playlist-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func any(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func cell(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// Into the folder: through Files on a phone, the sidebar's Folders on
    /// an iPad.
    private func openFolder(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let files = app.buttons["home-files"]
        if files.waitForExistence(timeout: 15), files.isHittable {
            files.tap()
        } else {
            let folders = app.cells.containing(.any, identifier: "sidebar-folders").firstMatch
            XCTAssertTrue(folders.waitForExistence(timeout: 10), "no Folders in the sidebar", file: file, line: line)
            folders.tap()
        }
        let row = app.staticTexts["Talks"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the folder is not listed", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.navigationBars["Talks"].waitForExistence(timeout: 10), "the folder did not open", file: file, line: line)
    }

    /// The three recordings in the order the folder shows them.
    private func shownOrder(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        for name in talks {
            XCTAssertTrue(cell(name, in: app).waitForExistence(timeout: 10), "\(name) is not in the folder", file: file, line: line)
        }
        return talks.sorted { a, b in
            let (fa, fb) = (cell(a, in: app).frame, cell(b, in: app).frame)
            return fa.minY == fb.minY ? fa.minX < fb.minX : fa.minY < fb.minY
        }
    }

    private func position(_ app: XCUIApplication) -> String? { any("queue-position", in: app).value as? String }

    private func waitForPosition(_ text: String, in app: XCUIApplication, timeout: TimeInterval = 10) async {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text),
                                              object: any("queue-position", in: app))
        await fulfillment(of: [shown], timeout: timeout)
    }

    private func title(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.navigationBars[name]
    }

    func testAFolderPlaysAsAList() async throws {
        continueAfterFailure = false
        let (library, _) = try await seed()
        let app = launch(library)
        defer { app.terminate() }
        openFolder(in: app)
        XCTAssertFalse(cell("Outside talk", in: app).exists, "a recording outside the folder is shown in it")
        let order = shownOrder(in: app)

        cell(order[1], in: app).tap()
        XCTAssertTrue(any("queue-bar", in: app).waitForExistence(timeout: 20), "no list row in the player")
        XCTAssertEqual(position(app), "2 of 3")
        XCTAssertTrue(title(order[1], in: app).exists)
        snap(app, "player")

        let next = app.buttons["queue-next"]
        next.tap()
        await waitForPosition("3 of 3", in: app)
        XCTAssertTrue(title(order[2], in: app).waitForExistence(timeout: 10), "Next did not open the next recording")
        XCTAssertFalse(next.isEnabled, "Next is offered past the end with repeat off")

        let repeatButton = app.buttons["queue-repeat"]
        repeatButton.tap()
        XCTAssertEqual(repeatButton.value as? String, "All")
        XCTAssertTrue(next.isEnabled, "repeat did not wrap Next round")
        next.tap()
        await waitForPosition("1 of 3", in: app)
        XCTAssertTrue(title(order[0], in: app).waitForExistence(timeout: 10))
        app.buttons["queue-previous"].tap()
        await waitForPosition("3 of 3", in: app)
        XCTAssertTrue(title(order[2], in: app).waitForExistence(timeout: 10), "Previous did not wrap back round")
        repeatButton.tap()
        XCTAssertEqual(repeatButton.value as? String, "This item")
        snap(app, "repeat-one")
        repeatButton.tap()
        XCTAssertEqual(repeatButton.value as? String, "Off")

        let shuffle = app.buttons["queue-shuffle"]
        shuffle.tap()
        XCTAssertEqual(shuffle.value as? String, "On")
        XCTAssertTrue(shuffle.isSelected)
        await waitForPosition("1 of 3", in: app)
        XCTAssertTrue(title(order[2], in: app).exists, "shuffling changed the one playing")
        shuffle.tap()
        XCTAssertEqual(shuffle.value as? String, "Off")
        await waitForPosition("3 of 3", in: app)

        // Back to the first, then played: the second follows by itself.
        app.buttons["queue-previous"].tap()
        await waitForPosition("2 of 3", in: app)
        app.buttons["queue-previous"].tap()
        await waitForPosition("1 of 3", in: app)
        app.buttons["media-play"].tap()
        await waitForPosition("2 of 3", in: app, timeout: 20)
        XCTAssertTrue(title(order[1], in: app).waitForExistence(timeout: 10), "the end of one did not open the next")
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Pause"),
                                                object: app.buttons["media-play"])
        await fulfillment(of: [playing], timeout: 10)
        snap(app, "advanced")
        app.buttons["file-preview-done"].tap()
    }

    /// Typing in one recording's transcript, then moving on in the list:
    /// what was typed is kept with that recording, and the next one's
    /// transcript is its own.
    func testTypingInATranscriptStaysWithItsRecording() async throws {
        continueAfterFailure = false
        let (library, ids) = try await seed()
        let app = launch(library)
        defer { app.terminate() }
        openFolder(in: app)
        let order = shownOrder(in: app)
        // From Alpha, the way that leads to another recording.
        let alphaPlace = try XCTUnwrap(order.firstIndex(of: "Alpha talk"))
        let (button, other) = alphaPlace < 2 ? ("queue-next", order[alphaPlace + 1]) : ("queue-previous", order[1])

        cell("Alpha talk", in: app).tap()
        XCTAssertTrue(any("queue-bar", in: app).waitForExistence(timeout: 20))
        app.buttons["media-transcript"].tap()
        let line = any("transcript-line-1", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.value as? String, "Alpha closes it.")
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        line.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "it.".count))
        line.typeText("early.")

        app.buttons[button].tap()
        XCTAssertTrue(title(other, in: app).waitForExistence(timeout: 10), "\(button) did not move on")
        let store = try LibraryStore(directory: library)
        let deadline = Date().addingTimeInterval(10)
        var alpha = try await store.transcript(of: ids["Alpha talk"]!)
        while Date() < deadline, alpha?.lines[1].text != "Alpha closes early." {
            try await Task.sleep(for: .milliseconds(250))
            alpha = try await store.transcript(of: ids["Alpha talk"]!)
        }
        XCTAssertEqual(alpha?.lines[1].text, "Alpha closes early.", "the typing was not kept with Alpha")
        let bravo = try await store.transcript(of: ids["Bravo talk"]!)
        XCTAssertEqual(bravo?.lines.map(\.text), bravoWords.lines.map(\.text), "Alpha's typing went into Bravo")
        XCTAssertEqual(bravo?.edited, false)
        let charlie = try await store.transcript(of: ids["Charlie talk"]!)
        XCTAssertNil(charlie, "Alpha's typing made Charlie a transcript")

        // The panel now shows the other recording's own words, or none.
        if other == "Bravo talk" {
            XCTAssertTrue(any("transcript-line-0", in: app).waitForExistence(timeout: 10))
            XCTAssertEqual(any("transcript-line-0", in: app).value as? String, "Bravo reads the minutes.")
        } else {
            XCTAssertTrue(any("transcript-privacy", in: app).waitForExistence(timeout: 10), "Charlie shows another's transcript")
        }
        snap(app, "transcript-moved-on")
    }

    /// A recording whose file is gone: reached with Next or Previous it says
    /// why, the list's row stays under it, and the list goes on from there.
    func testOneThatWillNotOpenShowsWhyAndTheListGoesOn() async throws {
        continueAfterFailure = false
        let (library, ids) = try await seed()
        let store = try LibraryStore(directory: library)
        let gone = "Bravo talk"
        let stored = try await store.filePayload(ids[gone]!)
        let payload = try XCTUnwrap(stored)
        try FileManager.default.removeItem(at: store.assets.url(for: payload.assetID, kind: .file))
        let app = launch(library)
        defer { app.terminate() }
        openFolder(in: app)
        let order = shownOrder(in: app)
        let place = try XCTUnwrap(order.firstIndex(of: gone))
        let start = place == 0 ? 1 : place - 1
        cell(order[start], in: app).tap()
        XCTAssertTrue(any("queue-bar", in: app).waitForExistence(timeout: 20))
        app.buttons[place == 0 ? "queue-previous" : "queue-next"].tap()

        XCTAssertTrue(title(gone, in: app).waitForExistence(timeout: 10), "the list did not move to it")
        XCTAssertTrue(any("file-preview-error", in: app).waitForExistence(timeout: 10), "nothing said it cannot open")
        XCTAssertTrue(any("queue-bar", in: app).exists, "the list's row went with the recording")
        await waitForPosition("\(place + 1) of 3", in: app)
        snap(app, "will-not-open")

        // On from there: to the next, or back to the one before at the end.
        let (button, then) = place < 2 ? ("queue-next", order[place + 1]) : ("queue-previous", order[1])
        XCTAssertTrue(app.buttons[button].isHittable, "\(button) cannot be pressed under the error")
        app.buttons[button].tap()
        XCTAssertTrue(title(then, in: app).waitForExistence(timeout: 10), "the list did not go on")
        XCTAssertTrue(any("media-audio", in: app).waitForExistence(timeout: 20), "the next did not open in the player")
        XCTAssertFalse(any("file-preview-error", in: app).exists)
    }

    func testTheListRowInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let (library, _) = try await seed()
        for (language, place) in [("fr", "2 sur 3"), ("es", "2 de 3")] {
            let app = launch(library, language: language)
            openFolder(in: app)
            let order = shownOrder(in: app)
            cell(order[1], in: app).tap()
            XCTAssertTrue(any("queue-bar", in: app).waitForExistence(timeout: 20))
            XCTAssertEqual(position(app), place)
            XCTAssertTrue(app.buttons["queue-next"].isHittable && app.buttons["queue-repeat"].isHittable
                          && app.buttons["queue-shuffle"].isHittable, "the row does not fit")
            snap(app, "player-\(language)")
            app.terminate()
        }
    }
}
