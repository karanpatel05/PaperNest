import XCTest
import PaperNestCore
import PaperNestStore

/// The player's transcript, end to end on the Simulator.
///
/// **The iOS Simulator cannot recognise speech** (probed 2026-11-25: no
/// working on-device model), so Transcribe is tested on the path it takes
/// there, saying so, and the rest with a transcript kept in the library
/// beforehand, as one made on a device would be. Recognition itself is
/// tested on the Mac (`TranscriptionTests`, `TranscriptModelTests`). Run on
/// a simulator no other session is testing on. Screenshots:
/// `/tmp/pn-transcript-shots`.
@MainActor final class TranscriptUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private let kept = Transcript(locale: "en_US", lines: [
        TranscriptLine(start: 0, end: 4, text: "The quarterly report is ready."),
        TranscriptLine(start: 5, end: 9, text: "Please review the budget."),
        TranscriptLine(start: 12, end: 16, text: "Thanks, see you on Friday."),
    ])

    /// A library with one recording, and `transcript` kept for it if given.
    private func seed(_ transcript: Transcript?) async throws -> (URL, ItemID) {
        let base = URL(fileURLWithPath: "/tmp/papernest-transcript-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        let source = base.appendingPathComponent("Budget memo.m4a")
        try await SyntheticDocuments.taggedAudio(seconds: 20, title: "Budget memo").write(to: source)
        let staged = try store.assets.store(contentsOf: source, kind: .file, originalFilename: "Budget memo.m4a")
        let item = try await store.createFileItem(named: "Budget memo", asset: staged, uti: "com.apple.m4a-audio",
                                                  originalFilename: "Budget memo.m4a")
        if let transcript { try await store.saveTranscript(transcript, for: item.id) }
        return (library, item.id)
    }

    private func launch(_ library: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", library.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-transcript-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func any(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Opens the recording and its transcript.
    private func openTranscript(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Budget memo")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "the recording is not in the library", file: file, line: line)
        cell.tap()
        XCTAssertTrue(any("media-audio", in: app).waitForExistence(timeout: 20), "it did not open", file: file, line: line)
        let button = app.buttons["media-transcript"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no Transcript in the player", file: file, line: line)
        button.tap()
        XCTAssertTrue(any("transcript-panel", in: app).waitForExistence(timeout: 10), "no transcript panel",
                      file: file, line: line)
    }

    private func text(of element: XCUIElement) -> String { element.value as? String ?? element.label }

    func testAKeptTranscriptJumpsAndIsCorrected() async throws {
        continueAfterFailure = false
        let (library, itemID) = try await seed(kept)
        let app = launch(library)
        defer { app.terminate() }
        openTranscript(in: app)
        let first = any("transcript-line-0", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertEqual(text(of: first), "The quarterly report is ready.")
        XCTAssertTrue(any("media-elapsed", in: app).exists, "the player's time is hidden behind the transcript")
        snap(app, "transcript")

        app.buttons["transcript-time-2"].tap()
        let elapsed = app.staticTexts["media-elapsed"]
        let jumped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0:12"), object: elapsed)
        await fulfillment(of: [jumped], timeout: 10)

        let second = any("transcript-line-1", in: app)
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        second.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "budget.".count))
        second.typeText("figures.")
        app.buttons["transcript-hide"].tap()
        XCTAssertTrue(any("media-audio", in: app).waitForExistence(timeout: 10), "Hide did not go back to the cover")

        app.buttons["media-transcript"].tap()
        XCTAssertTrue(any("transcript-line-1", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(text(of: any("transcript-line-1", in: app)), "Please review the figures.")
        XCTAssertTrue(any("transcript-footer", in: app).label.contains("Corrected by hand."), "not marked as corrected")
        let store = try LibraryStore(directory: library)
        let onDisk = try await store.transcript(of: itemID)
        XCTAssertEqual(onDisk?.lines[1].text, "Please review the figures.")
        XCTAssertEqual(onDisk?.edited, true)

        app.buttons["transcript-share"].tap()
        let shareSheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 10) || app.buttons["Copy"].waitForExistence(timeout: 5),
                      "Share did not open the share sheet")
        snap(app, "share")
    }

    /// Searched from Home by a word said in it, not in its name: the
    /// recording is listed, "In Recordings" says when, and a tap plays from
    /// there.
    func testARecordingIsFoundByWhatWasSaidAndPlaysFromThere() async throws {
        continueAfterFailure = false
        let (library, _) = try await seed(kept)
        let app = launch(library)
        defer { app.terminate() }
        let search = app.textFields["home-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 20), "no search on Home")
        search.tap()
        search.typeText("Friday\n")
        let hit = any("search-spoken-hit-0", in: app)
        XCTAssertTrue(hit.waitForExistence(timeout: 20), "the recording was not found by what was said in it")
        XCTAssertEqual(hit.value as? String, "0:12")
        XCTAssertTrue(hit.label.contains("Friday"), hit.label)
        XCTAssertTrue(any("search-spoken-hits", in: app).staticTexts["In Recordings"].exists
                      || app.staticTexts["In Recordings"].exists, "no In Recordings heading")
        snap(app, "search-spoken")
        hit.tap()
        XCTAssertTrue(any("media-audio", in: app).waitForExistence(timeout: 20), "the hit did not open the recording")
        let elapsed = app.staticTexts["media-elapsed"]
        let there = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0:12"), object: elapsed)
        await fulfillment(of: [there], timeout: 10)
    }

    /// The Simulator has no speech models: Transcribe says so, and keeps
    /// nothing. On a device that can transcribe, lines come instead.
    func testTranscribingSaysWhatTheDeviceCanDo() async throws {
        continueAfterFailure = false
        let (library, itemID) = try await seed(nil)
        let app = launch(library)
        defer { app.terminate() }
        openTranscript(in: app)
        let privacy = any("transcript-privacy", in: app)
        XCTAssertTrue(privacy.waitForExistence(timeout: 10))
        XCTAssertTrue(privacy.label.contains("on this device"), privacy.label)
        for language in ["en_US", "fr_FR", "es_ES"] {
            XCTAssertTrue(app.buttons["transcript-language-\(language)"].exists, "no \(language)")
        }
        app.buttons["transcript-language-fr_FR"].tap()
        XCTAssertTrue(app.buttons["transcript-language-fr_FR"].isSelected)
        app.buttons["transcript-language-en_US"].tap()
        snap(app, "start")
        app.buttons["transcript-start"].tap()

        let message = any("transcript-message", in: app)
        let line = any("transcript-line-0", in: app)
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, !message.exists, !line.exists { try await Task.sleep(for: .milliseconds(250)) }
        if message.exists {
            XCTAssertEqual(message.label, "Transcription isn’t available on this device.")
            let store = try LibraryStore(directory: library)
            let none = try await store.transcript(of: itemID)
            XCTAssertNil(none, "something was kept")
        } else {
            XCTAssertTrue(line.exists, "neither lines nor a message came")
        }
        snap(app, "transcribe-result")
    }

    func testTranscribeAgainAsksAndDeleteClears() async throws {
        continueAfterFailure = false
        var corrected = kept
        corrected.edited = true
        let (library, itemID) = try await seed(corrected)
        let app = launch(library)
        defer { app.terminate() }
        openTranscript(in: app)
        XCTAssertTrue(any("transcript-line-0", in: app).waitForExistence(timeout: 10))

        app.buttons["transcript-options"].tap()
        let again = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                     "transcript-again", "Transcribe Again…")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        again.tap()
        let confirm = app.buttons["Transcribe Again…"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "corrections would be replaced without asking")
        XCTAssertTrue(app.staticTexts["Your corrections will be replaced."].exists)
        confirm.tap()
        XCTAssertTrue(app.buttons["transcript-start"].waitForExistence(timeout: 10), "not back to choosing a language")
        app.buttons["transcript-redo-cancel"].tap()
        XCTAssertTrue(any("transcript-line-0", in: app).waitForExistence(timeout: 10), "the transcript did not come back")

        app.buttons["transcript-options"].tap()
        let delete = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                      "transcript-delete", "Delete Transcript")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirmDelete = app.buttons["Delete Transcript"]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 5))
        confirmDelete.tap()
        XCTAssertTrue(any("transcript-privacy", in: app).waitForExistence(timeout: 10), "the transcript is still shown")
        let store = try LibraryStore(directory: library)
        let gone = try await store.transcript(of: itemID)
        XCTAssertNil(gone, "the transcript is still in the library")
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let (library, _) = try await seed(nil)
        for (language, start, privacyWord) in [("fr", "Transcrire", "sur cet appareil"), ("es", "Transcribir", "en este dispositivo")] {
            let app = launch(library, language: language)
            openTranscript(in: app)
            let startButton = app.buttons["transcript-start"]
            XCTAssertTrue(startButton.waitForExistence(timeout: 10))
            XCTAssertEqual(startButton.label, start)
            XCTAssertTrue(any("transcript-privacy", in: app).label.contains(privacyWord))
            snap(app, "start-\(language)")
            app.terminate()
        }
    }
}
