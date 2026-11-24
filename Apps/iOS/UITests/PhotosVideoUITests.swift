import UniformTypeIdentifiers
import XCTest
import PaperNestCore
import PaperNestStore

/// Import → Files… or Photos… (owner, 2026-11-24), a video brought in from
/// the photo library, and a video saved back to it, end to end.
///
/// The run prepares the Simulator first, because a test cannot: it adds a
/// generated video to the photo library (`simctl addmedia`) and grants
/// add-only Photos access (`simctl privacy grant photos-add`), and it counts
/// the Simulator's photo folder before and after, so what landed there is
/// checked as well as what the app says. Run on a simulator no other session
/// is testing on. Screenshots: `/tmp/pn-photos-shots`.
@MainActor final class PhotosVideoUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// A library holding `files`, each stored as an import stores it.
    private func seed(_ files: [(Data, String)]) async throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/papernest-photos-video-\(UUID().uuidString)")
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

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-photos-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A menu item, by its identifier or, where the system's menu does not
    /// carry it, by its words.
    private func menuItem(_ identifier: String, _ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, label)).firstMatch
    }

    private func openInfo(of name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20), "\(name) is not in the library", file: file, line: line)
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["media-video"].firstMatch.waitForExistence(timeout: 20),
                      "\(name) did not open in the player", file: file, line: line)
        app.buttons["file-preview-info"].tap()
    }

    func testImportOffersFilesOrPhotosAndAVideoFromPhotosOpensInThePlayer() async throws {
        continueAfterFailure = false
        let library = try await seed([])
        let app = launch(library)
        defer { app.terminate() }
        let card = app.buttons["home-import"]
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        let files = menuItem("import-files", "Files…", in: app)
        let photos = menuItem("import-photos", "Photos…", in: app)
        XCTAssertTrue(files.waitForExistence(timeout: 5), "Import File did not offer Files…")
        XCTAssertTrue(photos.exists, "Import File did not offer Photos…")
        snap(app, "import-menu")

        files.tap()
        let cancel = app.navigationBars.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "Files… did not open the file picker")
        cancel.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10))

        card.tap()
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        photos.tap()
        // The system's picker. The run added a generated video to the library;
        // any video in the grid will do. The grid itself is labelled with all
        // of its items ("Video, …, Photo, …"), so one cell is told from it by
        // having a single item in its label.
        // "Video, three seconds, …": an item, not iPad's "Videos" album in
        // the picker's sidebar.
        let videos = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND NOT (label CONTAINS %@) AND NOT (label CONTAINS %@)",
            "Video, ", ", Photo,", ", Video,"))
        XCTAssertTrue(videos.firstMatch.waitForExistence(timeout: 20), "the photo picker shows no video")
        snap(app, "photos-picker")
        // The grid is drawn by the picker's own process: its cells are seen
        // but not "hittable" to XCUITest, so they are tapped where they are.
        videos.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // "Add" on a phone; a checkmark called "Done" on an iPad.
        let add = app.buttons.matching(NSPredicate(format: "label IN %@", ["Add", "Done"])).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "no Add in the picker")
        XCTAssertTrue(add.waitForEnabled(timeout: 10), "nothing was picked")
        add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let save = app.buttons["import-location-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 30), "no place was asked for")
        save.tap()
        XCTAssertTrue(app.descendants(matching: .any)["media-video"].firstMatch.waitForExistence(timeout: 30),
                      "the video from Photos did not open in the player")
        snap(app, "video-from-photos")

        let store = try LibraryStore(directory: library)
        let items = try await store.items(in: .all)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.item.kind, .file, "the video was not kept as a file")
        XCTAssertTrue(items.first?.file.map { UTType($0.uti)?.conforms(to: .movie) == true } ?? false,
                      "kept as \(items.first?.file?.uti ?? "nothing")")
    }

    func testAVideoIsSavedToPhotosFromItsInfo() async throws {
        continueAfterFailure = false
        let clip = try await SyntheticDocuments.videoClip(frames: 30, framesPerSecond: 10)
        let library = try await seed([(clip, "Harbour clip.mov")])
        let app = launch(library)
        defer { app.terminate() }
        openInfo(of: "Harbour clip", in: app)
        let save = app.buttons["file-save-photos"]
        XCTAssertTrue(save.waitForExistence(timeout: 20), "no Save to Photos for a video Photos can take")
        XCTAssertEqual(save.label, "Save to Photos")
        save.tap()
        let result = app.staticTexts["file-photos-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 30), "nothing said how saving went")
        XCTAssertEqual(result.label, "Added to Photos.")
        snap(app, "saved-to-photos")
    }

    /// No Save to Photos for sound alone: Photos does not keep it.
    func testAudioHasNoSaveToPhotos() async throws {
        continueAfterFailure = false
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 3, title: "Walk")
        let library = try await seed([(audio, "Walk.m4a")])
        let app = launch(library)
        defer { app.terminate() }
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Walk")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 20))
        cell.tap()
        XCTAssertTrue(app.descendants(matching: .any)["media-audio"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["file-preview-info"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["file-share"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["file-save-photos"].exists)
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let clip = try await SyntheticDocuments.videoClip(frames: 30, framesPerSecond: 10)
        let library = try await seed([(clip, "Port.mov")])
        for (language, filesLabel, photosLabel, saveLabel, cancelLabel) in [
            ("fr", "Fichiers…", "Photos…", "Enregistrer dans Photos", "Annuler"),
            ("es", "Archivos…", "Fotos…", "Guardar en Fotos", "Cancelar"),
        ] {
            let app = launch(library, language: language)
            let card = app.buttons["home-import"]
            XCTAssertTrue(card.waitForExistence(timeout: 20))
            card.tap()
            let files = menuItem("import-files", filesLabel, in: app)
            XCTAssertTrue(files.waitForExistence(timeout: 5), "\(language): no \(filesLabel)")
            XCTAssertEqual(files.label, filesLabel)
            XCTAssertEqual(menuItem("import-photos", photosLabel, in: app).label, photosLabel)
            snap(app, "import-menu-\(language)")
            files.tap()
            let cancel = app.navigationBars.buttons[cancelLabel]
            XCTAssertTrue(cancel.waitForExistence(timeout: 15), "\(language): \(filesLabel) did not open the file picker")
            cancel.tap()
            openInfo(of: "Port", in: app)
            let save = app.buttons["file-save-photos"]
            XCTAssertTrue(save.waitForExistence(timeout: 20))
            XCTAssertEqual(save.label, saveLabel)
            snap(app, "save-to-photos-\(language)")
            app.terminate()
        }
    }
}

private extension XCUIElement {
    /// Waits until the element is enabled, as the picker's Add becomes once
    /// something is chosen.
    func waitForEnabled(timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
