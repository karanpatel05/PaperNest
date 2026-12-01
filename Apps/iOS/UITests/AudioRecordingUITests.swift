import AVFoundation
import XCTest
import PaperNestCore
import PaperNestStore

/// Audio in a notebook: Record Audio from the title menu shows the capsule,
/// Stop keeps the recording in the library, Recordings… lists it, it plays
/// to its end, and Delete (asked about first) takes it and its audio away.
///
/// The Simulator cannot be made to hear, so a debug launch argument hands
/// the app a short, quiet tone to keep as what was "recorded"; the real
/// microphone path is not driven here.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class AudioRecordingUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-recording-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Six seconds of a quiet 440 Hz tone, as AAC in an M4A: long enough to
    /// be seen playing between two looks on a busy iPad.
    private func tone(seconds: Double = 6) throws -> URL {
        let url = URL(fileURLWithPath: "/tmp/papernest-tone-\(UUID().uuidString).m4a")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let rate = 44_100.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let frames = AVAudioFrameCount(rate * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) { samples[i] = 0.02 * sinf(2 * .pi * 440 * Float(i) / Float(rate)) }
        do {
            // Written and closed at the end of this scope.
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                                                                   AVSampleRateKey: rate, AVNumberOfChannelsKey: 1])
            try file.write(from: buffer)
        }
        return url
    }

    private func open(language: String = "en", recordingFile: URL) async throws -> (XCUIApplication, LibraryStore, ItemID) {
        let directory = URL(fileURLWithPath: "/tmp/papernest-recording-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Lectures", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined)),
        ], assets: [])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Lectures", "-PaperNestDebugRecordingFile", recordingFile.path,
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "the notebook did not open")
        return (app, store, item.id)
    }

    private func chooseFromTitleMenu(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lectures")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "no title to open the menu from", file: file, line: line)
        title.tap()
        let entry = app.buttons[name]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "\(name) is not in the title menu", file: file, line: line)
        entry.tap()
    }

    private func waitForRecordings(_ store: LibraryStore, _ item: ItemID, count: Int) async throws -> [Recording] {
        var listed: [Recording] = []
        for _ in 0..<60 {
            listed = try await store.recordings(of: item)
            if listed.count == count { return listed }
            try await Task.sleep(for: .milliseconds(250))
        }
        return listed
    }

    func testRecordStopListPlayAndDelete() async throws {
        let (app, store, item) = try await open(recordingFile: try tone())
        defer { app.terminate() }

        chooseFromTitleMenu(app, "Record Audio")
        let capsule = app.descendants(matching: .any)["recording-capsule"].firstMatch
        XCTAssertTrue(capsule.waitForExistence(timeout: 5), "no recording capsule")
        let stop = app.buttons["recording-stop"]
        XCTAssertTrue(stop.exists && stop.isHittable, "no Stop on the capsule")
        sleep(2)
        snap(app, "recording")
        // Recording while reading: Reading View, a full-screen cover on the
        // iPhone, does not stop it.
        chooseFromTitleMenu(app, "Reading View")
        let doneReading = app.buttons["reading-view-done"]
        XCTAssertTrue(doneReading.waitForExistence(timeout: 10), "Reading View did not open")
        doneReading.tap()
        XCTAssertTrue(capsule.waitForExistence(timeout: 5), "Reading View stopped the recording")
        stop.tap()
        XCTAssertTrue(capsule.waitForNonExistence(timeout: 10), "the capsule stayed after Stop")
        let saved = try await waitForRecordings(store, item, count: 1)
        XCTAssertEqual(saved.count, 1, "Stop did not keep the recording")
        XCTAssertEqual(saved.first?.name, "Recording 1")
        XCTAssertEqual(saved.first?.duration ?? 0, 6, accuracy: 0.3, "not the recording's length")

        chooseFromTitleMenu(app, "Recordings…")
        let row = app.descendants(matching: .any)["recording-row-0"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the recording is not listed")
        XCTAssertTrue(row.label.contains("Recording 1") && row.label.contains("0:06"), "the row says \(row.label)")
        let play = app.buttons["recording-play-0"]
        XCTAssertEqual(play.value as? String, "Paused")
        play.tap()
        for _ in 0..<30 where play.value as? String != "Playing" { usleep(100_000) }
        XCTAssertEqual(play.value as? String, "Playing", "it did not play")
        snap(app, "playing")
        // Six seconds long: it stops by itself at its end.
        for _ in 0..<150 where play.value as? String != "Paused" { usleep(100_000) }
        XCTAssertEqual(play.value as? String, "Paused", "it did not stop at its end")

        let url = try await store.audioURL(of: try XCTUnwrap(saved.first))
        app.buttons["recording-delete-0"].tap()
        let confirm = app.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete was not asked about")
        confirm.tap()
        XCTAssertTrue(app.descendants(matching: .any)["recordings-empty"].firstMatch.waitForExistence(timeout: 5),
                      "the list does not say it is empty")
        let left = try await waitForRecordings(store, item, count: 0)
        XCTAssertTrue(left.isEmpty, "the recording is still in the library")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "its audio is still on disk")
        snap(app, "deleted")
        app.buttons["recordings-done"].tap()
    }

    func testTheMenuAndListInFrenchAndSpanish() async throws {
        let file = try tone()
        for (language, record, list, title) in [("fr", "Enregistrer l’audio", "Enregistrements…", "Enregistrements"),
                                                ("es", "Grabar audio", "Grabaciones…", "Grabaciones")] {
            let (app, _, _) = try await open(language: language, recordingFile: file)
            let menuTitle = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lectures")).firstMatch
            XCTAssertTrue(menuTitle.waitForExistence(timeout: 5))
            menuTitle.tap()
            XCTAssertTrue(app.buttons[record].waitForExistence(timeout: 5), "\(language): no \(record)")
            let listEntry = app.buttons[list]
            XCTAssertTrue(listEntry.exists, "\(language): no \(list)")
            listEntry.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "\(language): no \(title) list")
            let empty = app.descendants(matching: .any)["recordings-empty"].firstMatch
            XCTAssertTrue(empty.exists, "\(language): the empty list says nothing")
            XCTAssertLessThanOrEqual(empty.frame.maxX, app.frame.maxX, "\(language): the empty message runs off")
            snap(app, "list-\(language)")
            app.terminate()
        }
    }
}
