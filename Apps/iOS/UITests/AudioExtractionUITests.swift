import UniformTypeIdentifiers
import XCTest
import PaperTackCore
import PaperTackStore

/// Extract Audio and Convert to M4A from a media file's Info sheet, end to
/// end: the button, the new item beside the original, and the new item
/// playing. The media is generated (grey frames, silence). Each test makes
/// its own library. Run on a simulator no other session is testing on.
/// Screenshots: `/tmp/pn-audio-shots`.
@MainActor final class AudioExtractionUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func seed(_ files: [(Data, String)]) async throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/papertack-audio-\(UUID().uuidString)")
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
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-audio-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Opens `name` in the player and its Info sheet.
    private func openInfo(_ name: String, showing stage: String, in app: XCUIApplication,
                          file: StaticString = #filePath, line: UInt = #line) {
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "\(name) is not in the library", file: file, line: line)
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)[stage].firstMatch.waitForExistence(timeout: 20),
                      "\(name) did not open", file: file, line: line)
        app.buttons["file-preview-info"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["file-share"].firstMatch.waitForExistence(timeout: 20),
                      "Info did not open", file: file, line: line)
    }

    func testAVideosSoundIsSavedBesideItAndPlays() async throws {
        continueAfterFailure = false
        let movie = try await SyntheticMedia.movieWithSound(seconds: 3)
        let library = try await seed([(movie, "Harbour clip.mov")])
        let app = launch(library)
        defer { app.terminate() }
        openInfo("Harbour clip", showing: "media-video", in: app)
        let extract = app.buttons["file-extract-audio"]
        XCTAssertTrue(extract.waitForExistence(timeout: 20), "no Extract Audio for a video with sound")
        XCTAssertEqual(extract.label, "Extract Audio")
        extract.tap()
        let result = app.staticTexts["file-extract-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 30), "nothing said where the sound went")
        XCTAssertEqual(result.label, "Saved as “Harbour clip (Audio)”, next to this file.")
        snap(app, "extracted")

        let store = try LibraryStore(directory: library)
        let items = try await store.items(in: .all)
        XCTAssertEqual(Set(items.map(\.item.name)), ["Harbour clip", "Harbour clip (Audio)"])
        XCTAssertEqual(items.first { $0.item.name == "Harbour clip (Audio)" }?.file?.uti, "com.apple.m4a-audio")

        // The new item is in the library, and plays.
        app.buttons["file-details-done"].tap()
        app.buttons["file-preview-done"].tap()
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Harbour clip (Audio)")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "the new item is not in the library")
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["media-audio"].firstMatch.waitForExistence(timeout: 20),
                      "the sound did not open in the player")
        XCTAssertEqual(app.staticTexts["media-remaining"].value as? String, "−0:03")
    }

    func testAWAVIsConvertedToM4A() async throws {
        continueAfterFailure = false
        let wave = SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 44_100, title: "Walk")
        let library = try await seed([(wave, "Walk.wav")])
        let app = launch(library)
        defer { app.terminate() }
        openInfo("Walk", showing: "media-audio", in: app)
        let convert = app.buttons["file-extract-audio"]
        XCTAssertTrue(convert.waitForExistence(timeout: 20), "no Convert to M4A for a WAV")
        XCTAssertEqual(convert.label, "Convert to M4A")
        convert.tap()
        let result = app.staticTexts["file-extract-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        XCTAssertEqual(result.label, "Saved as “Walk (M4A)”, next to this file.")
    }

    /// Nothing to offer for an M4A already, or a video with no sound.
    func testNoOfferWhereThereIsNothingToSave() async throws {
        continueAfterFailure = false
        let m4a = try await SyntheticDocuments.taggedAudio(seconds: 2, title: "Talk")
        let silent = try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10)
        let library = try await seed([(m4a, "Talk.m4a"), (silent, "Grey.mov")])
        let app = launch(library)
        defer { app.terminate() }
        openInfo("Talk", showing: "media-audio", in: app)
        XCTAssertFalse(app.buttons["file-extract-audio"].waitForExistence(timeout: 3), "offered for an M4A")
        app.buttons["file-details-done"].tap()
        app.buttons["file-preview-done"].tap()
        openInfo("Grey", showing: "media-video", in: app)
        XCTAssertFalse(app.buttons["file-extract-audio"].waitForExistence(timeout: 3), "offered for a silent video")
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let movie = try await SyntheticMedia.movieWithSound(seconds: 2)
        let library = try await seed([(movie, "Port.mov")])
        for (language, label) in [("fr", "Extraire l’audio"), ("es", "Extraer audio")] {
            let app = launch(library, language: language)
            openInfo("Port", showing: "media-video", in: app)
            let extract = app.buttons["file-extract-audio"]
            XCTAssertTrue(extract.waitForExistence(timeout: 20))
            XCTAssertEqual(extract.label, label)
            snap(app, "extract-\(language)")
            app.terminate()
        }
    }
}
