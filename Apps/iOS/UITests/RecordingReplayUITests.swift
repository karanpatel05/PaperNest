import AVFoundation
import XCTest
import PaperTackCore
import PaperTackStore

/// A recording played with the notes: three lines written 1, 3 and 15 seconds
/// into a 30-second recording. Play with Notes closes the list and shows the
/// playback bar. Paused, the page shows as written exactly the lines written
/// by the time on the bar, and holds; a tap on the last line plays from when
/// it was written, a tap on the first goes back; playing on, the last line
/// fills in once playback passes it; Stop ends it and the page shows its ink
/// again. Checks are made paused, so a busy Mac cannot change their answer.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class RecordingReplayUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-replay-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// `seconds` of a quiet tone, as AAC in an M4A.
    private func tone(seconds: Double) throws -> Data {
        let url = URL(fileURLWithPath: "/tmp/papertack-replay-tone-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let rate = 44_100.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = AVAudioFrameCount(rate * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) { samples[i] = 0.02 * sinf(2 * .pi * 440 * Float(i) / Float(rate)) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                                                                   AVSampleRateKey: rate, AVNumberOfChannelsKey: 1])
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    /// A notebook with three lines across it, at a quarter, a half and three
    /// quarters of the way down, saved 1, 3 and 15 seconds into its recording.
    private func open() async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papertack-replay-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Lecture", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let page = try await store.pages(of: item.id)[0]
        let began = Date().addingTimeInterval(-3600)
        for (index, (y, seconds)) in [(200.0, 1.0), (400.0, 3.0), (600.0, 15.0)].enumerated() {
            let line = InkStroke(tool: .pen, color: RGBAColor(red: 0.1, green: 0.2, blue: 0.8), width: 6,
                                 points: [InkPoint(x: 120, y: y, time: 0), InkPoint(x: 480, y: y, time: 0.3)])
            try await store.saveObject(PageObject(pageID: page.id, zKey: "a\(index)", payload: .ink(line),
                                                  modifiedAt: began.addingTimeInterval(seconds)))
        }
        // Thirty seconds: time to spare while a busy Simulator answers.
        _ = try await store.addRecording(try tone(seconds: 30), duration: 30, named: "Recording 1", startedAt: began, to: item.id)
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Lecture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "the notebook did not open")
        return app
    }

    /// Looked up afresh each time: an element kept from an earlier look is
    /// not found again once the replay has redrawn (seen on iPhone 17).
    private func ink(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "recording-replay-ink").firstMatch
    }

    private func bar(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "playback-capsule").firstMatch
    }

    /// How many of the three lines the page shows as written.
    private func written(_ app: XCUIApplication) -> Int? {
        let ink = ink(app)
        guard ink.exists, let value = ink.value as? String,
              let range = value.range(of: #"\d+(?= of 3)"#, options: .regularExpression) else { return nil }
        return Int(value[range])
    }

    /// The whole seconds the playback bar shows as played.
    private func played(_ app: XCUIApplication) -> Int? {
        let text = bar(app).staticTexts.firstMatch
        guard text.exists, let range = text.label.range(of: #"\d+:\d\d(?= /)"#, options: .regularExpression) else { return nil }
        let parts = text.label[range].split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
    }

    /// Waits up to `seconds` for `condition`, looking again every quarter
    /// second, and stops as soon as it holds. (Not `for _ in 0..<n where`:
    /// that only skips the body, so it always makes all `n` looks and then
    /// answers late, after a 6 or 12 s clip had ended on a busy Simulator.)
    @discardableResult
    private func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            usleep(250_000)
        }
        return true
    }

    /// The lines are written 1, 3 and 15 s in: how many are by `seconds`.
    private func expected(at seconds: Int) -> Int { [1, 3, 15].filter { $0 <= seconds }.count }

    /// Pauses, and returns what the bar and the page then say. Paused, both
    /// hold still, so what they say does not depend on how busy the Mac is.
    private func pause(_ app: XCUIApplication) -> (played: Int?, written: Int?) {
        let pause = app.buttons["playback-pause"]
        if pause.value as? String != "Paused" { pause.tap() }
        wait(5) { pause.value as? String == "Paused" }
        XCTAssertEqual(pause.value as? String, "Paused")
        return (played(app), written(app))
    }

    func testTheInkFillsInAsItPlaysAndATapPlaysFromALine() async throws {
        let app = try await open()
        defer { app.terminate() }
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lecture")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        app.buttons["Recordings…"].tap()
        let replay = app.buttons["recording-replay-0"]
        XCTAssertTrue(replay.waitForExistence(timeout: 10), "no Play with Notes")
        replay.tap()

        XCTAssertTrue(bar(app).waitForExistence(timeout: 10), "no playback bar over the page")
        XCTAssertTrue(ink(app).waitForExistence(timeout: 5), "the page does not replay its ink")
        func state() -> String {
            "ink \(String(describing: ink(app).exists ? ink(app).value : "gone")), bar \(bar(app).staticTexts.firstMatch.exists ? bar(app).staticTexts.firstMatch.label : "gone")"
        }

        // Paused: the page shows the lines written by the time on the bar,
        // and stays so.
        let first = pause(app)
        let firstPlayed = try XCTUnwrap(first.played, state())
        XCTAssertEqual(first.written, expected(at: firstPlayed), "the ink does not match the time played: \(state())")
        sleep(2)
        XCTAssertEqual(played(app), first.played, "it went on while paused: \(state())")
        XCTAssertEqual(written(app), first.written, "it went on while paused: \(state())")
        snap(app, "paused")

        // A tap on the last line plays from when it was begun (14.7 s): far
        // enough from the first that going back is plain however slow.
        let page = app.images["document-page-image"]
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        let last = pause(app)
        let lastPlayed = try XCTUnwrap(last.played, state())
        XCTAssertGreaterThanOrEqual(lastPlayed, 14, "a tap on the last line did not play from it: \(state())")
        XCTAssertEqual(last.written, expected(at: lastPlayed), "the ink does not match the time played: \(state())")

        // A tap on the first line goes back to when it was written (0.7 s).
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        let back = pause(app)
        let backPlayed = try XCTUnwrap(back.played, state())
        XCTAssertLessThan(backPlayed, lastPlayed, "a tap on the first line did not go back: \(state())")
        XCTAssertEqual(back.written, expected(at: backPlayed), "the ink does not match the time played: \(state())")
        snap(app, "after-tap")

        // Playing on, the last line fills in as playback passes 15 s.
        app.buttons["playback-pause"].tap()
        XCTAssertTrue(wait(25) { written(app) == 3 }, "the ink did not fill in as it played: \(state())")
        let filled = pause(app)
        XCTAssertGreaterThanOrEqual(filled.played ?? 0, 15, "the last line was shown before its time: \(state())")
        XCTAssertEqual(filled.written, 3, "the ink does not match the time played: \(state())")

        app.buttons["playback-stop"].tap()
        XCTAssertTrue(bar(app).waitForNonExistence(timeout: 5), "the playback bar stayed after Stop")
        XCTAssertFalse(ink(app).exists, "the page still replays after Stop")
    }
}
