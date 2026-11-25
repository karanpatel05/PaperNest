import XCTest
import PaperNestCore
import PaperNestStore

/// Audio and video file items open in the player, end to end: tapped in the
/// library, played, skipped, scrubbed, sped up, filled, played to the end and
/// played again after a relaunch. The media is generated (silent audio, flat
/// grey frames), so nothing is ever heard. Each test makes its own library,
/// with each file stored as an import stores it. Screenshots:
/// `/tmp/pn-media-shots`.
///
/// Run these on a simulator no other session is testing on: another
/// session's run reinstalls the same test runner, and the system kills this
/// one when it does (SIGKILL, seen in the simulator's log on 2026-11-24).
@MainActor final class MediaPlayerUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// A library holding each file as the Files picker would leave it: the
    /// bytes stored as an asset, under the type the system gives the name.
    private func seed(_ files: [(Data, String)]) async throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/papernest-media-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        for (data, filename) in files {
            let source = base.appendingPathComponent(filename)
            try data.write(to: source)
            let type = try XCTUnwrap(try source.resourceValues(forKeys: [.contentTypeKey]).contentType)
            let staged = try store.assets.store(contentsOf: source, kind: .file, originalFilename: filename)
            try await store.createFileItem(named: (filename as NSString).deletingPathExtension, asset: staged,
                                           uti: type.identifier, originalFilename: filename)
        }
        return library
    }

    private func launch(_ library: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", library.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func open(_ name: String, in app: XCUIApplication, showing stage: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "\(name) is not in the library", file: file, line: line)
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)[stage].firstMatch.waitForExistence(timeout: 20),
                      "\(name) did not open in the player", file: file, line: line)
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-media-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    @discardableResult
    private func wait(_ element: XCUIElement, _ format: String, _ argument: Any, timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, argumentArray: [argument]), object: element)
        let met = XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
        XCTAssertTrue(met, "\(element.identifier): \(format) \(argument); label \(element.label), value \(value(element))",
                      file: file, line: line)
        return met
    }

    func testAnAudioFilePlaysSkipsScrubsAndPlaysAgainAfterARelaunch() async throws {
        continueAfterFailure = false
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 20, title: "Morning Walk", artist: "Ana Ruiz")
        let library = try await seed([(audio, "Walk recording.m4a")])
        var app = launch(library)
        open("Walk recording", in: app, showing: "media-audio")
        let elapsed = app.staticTexts["media-elapsed"], remaining = app.staticTexts["media-remaining"]
        XCTAssertEqual(value(elapsed), "0:00")
        XCTAssertEqual(value(remaining), "−0:20")
        let tags = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Ana Ruiz")).firstMatch
        XCTAssertTrue(tags.exists && tags.label.contains("Morning Walk"), "the file's own title and artist are not shown")

        app.buttons["media-forward"].tap()
        wait(elapsed, "value == %@", "0:15")
        XCTAssertEqual(value(remaining), "−0:05")
        app.buttons["media-back"].tap()
        wait(elapsed, "value == %@", "0:00")

        let play = app.buttons["media-play"]
        XCTAssertEqual(play.label, "Play")
        play.tap()
        wait(play, "label == %@", "Pause")
        wait(elapsed, "value != %@", "0:00", timeout: 15)
        play.tap()
        wait(play, "label == %@", "Play")

        let speed = app.buttons["media-speed"]
        XCTAssertEqual(value(speed), "1×")
        speed.tap()
        wait(speed, "value == %@", "1.25×")

        app.sliders["media-scrubber"].adjust(toNormalizedSliderPosition: 0.5)
        wait(elapsed, "value IN %@", ["0:09", "0:10", "0:11"])
        snap(app, "audio")

        // The details sheet still shares the file: it makes its own copy.
        app.buttons["file-preview-info"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["file-share"].firstMatch.waitForExistence(timeout: 15),
                      "the file cannot be shared from its details")
        app.buttons["file-details-done"].tap()
        app.buttons["file-preview-done"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["media-audio"].firstMatch.waitForNonExistence(timeout: 10))
        app.terminate()

        app = launch(library)
        defer { app.terminate() }
        open("Walk recording", in: app, showing: "media-audio")
        // Twenty seconds is a short clip: it is not picked up where it was left.
        XCTAssertEqual(value(app.staticTexts["media-elapsed"]), "0:00", "a short clip did not start at the beginning")
        XCTAssertFalse(app.staticTexts["media-resumed"].exists)
        app.buttons["media-play"].tap()
        wait(app.staticTexts["media-elapsed"], "value != %@", "0:00", timeout: 15)
    }

    /// A ninety-second recording left at 0:45 opens there again, after Done
    /// and after a relaunch, saying so; Start Over goes back and forgets it.
    func testALongRecordingOpensWhereItWasLeft() async throws {
        continueAfterFailure = false
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 90, title: "Long talk")
        let library = try await seed([(audio, "Long talk.m4a")])
        var app = launch(library)
        open("Long talk", in: app, showing: "media-audio")
        let elapsed = app.staticTexts["media-elapsed"]
        XCTAssertFalse(app.staticTexts["media-resumed"].exists, "picked up somewhere the first time")
        for _ in 0..<3 { app.buttons["media-forward"].tap() }
        wait(elapsed, "value == %@", "0:45")
        app.buttons["file-preview-done"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["media-audio"].firstMatch.waitForNonExistence(timeout: 10))

        open("Long talk", in: app, showing: "media-audio")
        wait(elapsed, "value == %@", "0:45")
        let resumed = app.staticTexts["media-resumed"]
        XCTAssertTrue(resumed.waitForExistence(timeout: 5), "nothing said where it was picked up")
        XCTAssertEqual(resumed.label, "Picked up at 0:45")
        app.buttons["file-preview-done"].tap()
        app.terminate()

        app = launch(library)
        defer { app.terminate() }
        open("Long talk", in: app, showing: "media-audio")
        wait(app.staticTexts["media-elapsed"], "value == %@", "0:45")
        XCTAssertTrue(app.staticTexts["media-resumed"].waitForExistence(timeout: 5), "not picked up after a relaunch")
        snap(app, "picked-up")
        app.buttons["media-start-over"].tap()
        wait(app.staticTexts["media-elapsed"], "value == %@", "0:00")
        XCTAssertFalse(app.staticTexts["media-resumed"].exists, "still says picked up after Start Over")
        app.buttons["file-preview-done"].tap()
        open("Long talk", in: app, showing: "media-audio")
        XCTAssertEqual(value(app.staticTexts["media-elapsed"]), "0:00", "Start Over did not forget the place")
    }

    /// With the app in the background, a recording keeps playing: the time
    /// has moved on when it comes back. **On the Simulator this shows only
    /// that PaperNest does not stop it itself.** A device suspends an app
    /// without the `audio` background mode and the sound stops; the Simulator
    /// does not: with the mode taken out of the built app, it still played
    /// 30 seconds in the background (measured 2026-11-24). The mode itself is
    /// checked in the built app's Info.plist, and on a device.
    func testARecordingKeepsPlayingInTheBackground() async throws {
        continueAfterFailure = false
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 90, title: "Background talk")
        let library = try await seed([(audio, "Background talk.m4a")])
        let app = launch(library)
        defer { app.terminate() }
        open("Background talk", in: app, showing: "media-audio")
        let elapsed = app.staticTexts["media-elapsed"]
        app.buttons["media-play"].tap()
        wait(app.buttons["media-play"], "label == %@", "Pause")
        wait(elapsed, "value != %@", "0:00", timeout: 15)
        let before = seconds(value(elapsed))

        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(6))
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["media-audio"].firstMatch.waitForExistence(timeout: 15))
        let after = seconds(value(app.staticTexts["media-elapsed"]))
        XCTAssertGreaterThanOrEqual(after - before, 5, "it stopped in the background: \(before) s, then \(after) s")
        app.buttons["media-play"].tap()
    }

    /// "1:05" as 65.
    private func seconds(_ time: String) -> Int {
        time.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    func testAMovieFillsTheScreenPlaysToTheEndAndStartsAgain() async throws {
        continueAfterFailure = false
        // Eight seconds: long enough that "Pause" is still showing when a
        // snapshot comes back late on a loaded machine (a 3-second clip had
        // already finished again at a load average of 300).
        let clip = try await SyntheticDocuments.videoClip(frames: 80, framesPerSecond: 10)
        let library = try await seed([(clip, "Harbour clip.mov")])
        let app = launch(library)
        defer { app.terminate() }
        open("Harbour clip", in: app, showing: "media-video")
        let elapsed = app.staticTexts["media-elapsed"]
        XCTAssertEqual(value(app.staticTexts["media-remaining"]), "−0:08")

        let fill = app.buttons["media-fill"]
        XCTAssertFalse(fill.isSelected)
        fill.tap()
        wait(fill, "selected == %@", true)

        let play = app.buttons["media-play"]
        play.tap()
        wait(play, "label == %@", "Pause")
        wait(play, "label == %@", "Play", timeout: 40)
        XCTAssertEqual(value(elapsed), "0:08", "it did not stop at the end")
        snap(app, "video")
        play.tap()
        wait(play, "label == %@", "Pause")
        XCTAssertTrue(["0:00", "0:01", "0:02"].contains(value(elapsed)), "Play at the end did not start again: \(value(elapsed))")
    }

    /// The controls in French and Spanish on a phone: whole, and reachable.
    func testTheControlsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 20, title: "Promenade du matin", artist: "Ana Ruiz")
        let library = try await seed([(audio, "Promenade.m4a")])
        for (language, back, speed) in [("fr", "Reculer de 15 secondes", "1,25×"), ("es", "Retroceder 15 segundos", "1,25×")] {
            let app = launch(library, language: language)
            open("Promenade", in: app, showing: "media-audio")
            XCTAssertEqual(app.buttons["media-back"].label, back)
            XCTAssertTrue(app.buttons["media-play"].isHittable && app.buttons["media-forward"].isHittable)
            app.buttons["media-speed"].tap()
            wait(app.buttons["media-speed"], "value == %@", speed)
            snap(app, "audio-\(language)")
            app.terminate()
        }
    }
}
