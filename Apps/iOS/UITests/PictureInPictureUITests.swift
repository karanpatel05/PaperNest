import XCTest
import PaperNestCore
import PaperNestStore

/// A video floating in picture in picture, end to end, through the system's
/// own floating window (springboard's "PIP-SBInteractionPassThroughView",
/// with "Restore fullscreen" and "Close Picture in Picture" once tapped).
///
/// **The iPhone Simulator has no picture in picture** (probed 2026-11-25:
/// `isPictureInPictureSupported()` is false), so there the button must be
/// absent; everything else runs on an iPad Simulator. Run on a simulator no
/// other session is testing on. Screenshots: `/tmp/pn-pip-shots`.
@MainActor final class PictureInPictureUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var floatingWindow: XCUIElement { springboard.windows["PIP-SBInteractionPassThroughView"] }

    private struct Seeded {
        let library: URL
        let ids: [String: ItemID]
    }

    /// "Harbour clip", a 70-second video, in All Documents; a folder "Clips"
    /// with two 12-second videos and a 3-second recording; and a folder
    /// "Pair" with a 20-second video and a 60-second one.
    private func seed() async throws -> Seeded {
        let base = URL(fileURLWithPath: "/tmp/papernest-pip-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        var ids: [String: ItemID] = [:]
        let videos: [(String, Int)] = [("Harbour clip", 700), ("Clip one", 120), ("Clip two", 120),
                                       ("Short clip", 200), ("Long clip", 600)]
        for (name, frames) in videos {
            let source = base.appendingPathComponent("\(name).mov")
            try await SyntheticDocuments.videoClip(frames: frames, framesPerSecond: 10).write(to: source)
            let staged = try store.assets.store(contentsOf: source, kind: .file, originalFilename: "\(name).mov")
            ids[name] = try await store.createFileItem(named: name, asset: staged, uti: "com.apple.quicktime-movie",
                                                       originalFilename: "\(name).mov").id
        }
        let talk = base.appendingPathComponent("Clip three talk.m4a")
        try await SyntheticDocuments.taggedAudio(seconds: 3, title: "Clip three talk").write(to: talk)
        let stagedTalk = try store.assets.store(contentsOf: talk, kind: .file, originalFilename: "Clip three talk.m4a")
        ids["Clip three talk"] = try await store.createFileItem(named: "Clip three talk", asset: stagedTalk,
                                                                uti: "com.apple.m4a-audio",
                                                                originalFilename: "Clip three talk.m4a").id
        let folder = try await store.createFolder(named: "Clips")
        try await store.move(["Clip one", "Clip two", "Clip three talk"].compactMap { ids[$0] }, to: folder.id)
        let pair = try await store.createFolder(named: "Pair")
        try await store.move(["Short clip", "Long clip"].compactMap { ids[$0] }, to: pair.id)
        return Seeded(library: library, ids: ids)
    }

    private func launch(_ library: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", library.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-pip-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func any(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func cell(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func seconds(_ text: String) -> Int {
        text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    private func elapsed(_ app: XCUIApplication) -> Int {
        seconds(app.staticTexts["media-elapsed"].value as? String ?? "0:00")
    }

    /// All Documents, from the sidebar.
    /// All Documents: the sidebar's row on an iPad, Home's Documents on a
    /// phone (through Files when Home does not show it).
    private func openAllDocuments(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.cells.containing(.any, identifier: "sidebar-documents").firstMatch
        let home = app.buttons["home-documents"], files = app.buttons["home-files"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !row.exists, !home.exists, !files.exists { usleep(250_000) }
        if row.exists, row.isHittable { row.tap(); return }
        if home.exists, home.isHittable { home.tap(); return }
        XCTAssertTrue(files.exists, "no way to All Documents", file: file, line: line)
        files.tap()
        // The phone runs this in English only (the rest needs an iPad).
        let listed = app.staticTexts["All Documents"].firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 10), "no All Documents under Files", file: file, line: line)
        listed.tap()
    }

    /// Opens `name` (a row of the list shown) and plays it.
    private func openAndPlay(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let row = cell(name, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 20), "\(name) is not shown", file: file, line: line)
        // On a phone the row can sit under the tab bar, where XCUITest still
        // counts it hittable (part of it shows) but a tap misses it.
        let tabs = app.buttons["home-tab"]
        let limit = tabs.exists ? tabs.frame.minY : app.windows.firstMatch.frame.maxY
        for _ in 0..<6 where row.frame.maxY > limit { app.swipeUp() }
        row.tap()
        XCTAssertTrue(any("media-video", in: app).waitForExistence(timeout: 20), "\(name) did not open as a video",
                      file: file, line: line)
        app.buttons["media-play"].tap()
    }

    /// Picture in picture, from the player's button: the player steps aside
    /// and the system's window floats.
    private func float(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async {
        let pip = app.buttons["media-pip"]
        XCTAssertTrue(pip.waitForExistence(timeout: 10), "no Picture in Picture in the player", file: file, line: line)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: pip)
        await fulfillment(of: [enabled], timeout: 10)
        pip.tap()
        XCTAssertTrue(floatingWindow.waitForExistence(timeout: 10), "no floating window", file: file, line: line)
        XCTAssertTrue(any("file-preview", in: app).waitForNonExistence(timeout: 10), "the player did not step aside",
                      file: file, line: line)
    }

    /// Floats the video while it is paused, then plays it from the window.
    /// A tap in the app waits for the app to settle, which it does not while
    /// a video plays (measured: up to 10 s), so timing-sensitive tests start
    /// it playing from the system's window instead.
    private func floatThenPlay(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async {
        await float(app, file: file, line: line)
        pressInWindow("Play", file: file, line: line)
    }

    /// The floating window's own button. A playing video's window shows its
    /// buttons once tapped; a paused one shows them already, and a tap would
    /// hide them.
    private func pressInWindow(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = floatingWindow.buttons[label]
        if !button.waitForExistence(timeout: 2) { floatingWindow.tap() }
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(label) in the floating window: "
                      + "\(floatingWindow.buttons.allElementsBoundByIndex.map(\.label))", file: file, line: line)
        button.tap()
    }

    private func openFolder(_ name: String = "Clips", in app: XCUIApplication, file: StaticString = #filePath,
                            line: UInt = #line) {
        let folders = app.cells.containing(.any, identifier: "sidebar-folders").firstMatch
        XCTAssertTrue(folders.waitForExistence(timeout: 15), "no Folders in the sidebar", file: file, line: line)
        folders.tap()
        let row = app.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the folder is not listed", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 10), file: file, line: line)
    }

    private func requirePad() throws {
        guard isPad else { throw XCTSkip("The iPhone Simulator has no picture in picture") }
    }

    // MARK: Tests

    /// Where the device has none, there is no button; where it has, there is.
    func testTheButtonIsThereOnlyWherePictureInPictureIs() async throws {
        continueAfterFailure = false
        let seeded = try await seed()
        let app = launch(seeded.library)
        defer { app.terminate() }
        openAllDocuments(in: app)
        openAndPlay("Harbour clip", in: app)
        XCTAssertTrue(app.buttons["file-preview-info"].waitForExistence(timeout: 10))
        if isPad {
            XCTAssertTrue(app.buttons["media-pip"].waitForExistence(timeout: 10), "no button on an iPad")
            XCTAssertEqual(app.buttons["media-pip"].label, "Picture in Picture")
        } else {
            XCTAssertFalse(app.buttons["media-pip"].exists, "a button that cannot work on this device")
        }
        snap("player")
    }

    func testAVideoFloatsOverTheLibraryAndComesBack() async throws {
        try requirePad()
        continueAfterFailure = false
        let seeded = try await seed()
        let app = launch(seeded.library)
        defer { app.terminate() }
        openAllDocuments(in: app)
        openAndPlay("Harbour clip", in: app)
        await float(app)
        XCTAssertTrue(cell("Harbour clip", in: app).isHittable, "the library is not usable under the floating video")
        snap("floating")
        try await Task.sleep(for: .seconds(4))

        pressInWindow("Restore fullscreen")
        XCTAssertTrue(any("media-video", in: app).waitForExistence(timeout: 10), "the player did not come back")
        XCTAssertTrue(app.navigationBars["Harbour clip"].exists)
        XCTAssertTrue(floatingWindow.waitForNonExistence(timeout: 10), "the window stayed after restoring")
        XCTAssertTrue(any("media-pip-placeholder", in: app).waitForNonExistence(timeout: 10),
                      "the picture did not come back to the player")
        XCTAssertGreaterThanOrEqual(elapsed(app), 3, "it did not play on while it floated")
        XCTAssertEqual(app.buttons["media-play"].label, "Pause", "it stopped on the way back")
        snap("restored")
        app.buttons["file-preview-done"].tap()
    }

    /// Closed from its window, the video stops: its place is written once and
    /// not moved on afterwards, and it opens there again.
    func testClosingTheWindowStopsTheVideo() async throws {
        try requirePad()
        continueAfterFailure = false
        let seeded = try await seed()
        let app = launch(seeded.library)
        defer { app.terminate() }
        openAllDocuments(in: app)
        openAndPlay("Harbour clip", in: app)
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, elapsed(app) < 7 { try await Task.sleep(for: .milliseconds(250)) }
        await float(app)
        pressInWindow("Close Picture in Picture")
        XCTAssertTrue(floatingWindow.waitForNonExistence(timeout: 10), "the window did not close")
        XCTAssertFalse(any("file-preview", in: app).exists, "the player came back on Close")

        let store = try LibraryStore(directory: seeded.library)
        let id = try XCTUnwrap(seeded.ids["Harbour clip"])
        let kept = try await store.playbackPosition(of: id)
        let closedAt = try XCTUnwrap(kept, "its place was not kept: it was not stopped")
        XCTAssertGreaterThanOrEqual(closedAt, 7)
        // Still playing unseen, it would write its place again within 10 s.
        try await Task.sleep(for: .seconds(12))
        let later = try await store.playbackPosition(of: id)
        XCTAssertEqual(later, closedAt, "it kept playing after Close")

        cell("Harbour clip", in: app).tap()
        XCTAssertTrue(any("media-resumed", in: app).waitForExistence(timeout: 20), "it did not open where it was closed")
    }

    /// Leaving the app while a video plays floats it by itself.
    func testLeavingTheAppFloatsThePlayingVideo() async throws {
        try requirePad()
        continueAfterFailure = false
        let seeded = try await seed()
        let app = launch(seeded.library)
        defer { app.terminate() }
        openAllDocuments(in: app)
        openAndPlay("Harbour clip", in: app)
        XCTAssertTrue(app.buttons["media-pip"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(2))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(floatingWindow.waitForExistence(timeout: 10), "leaving the app did not float the video")
        snap("left-the-app")
        app.activate()
        XCTAssertTrue(cell("Harbour clip", in: app).waitForExistence(timeout: 10))
        pressInWindow("Restore fullscreen")
        XCTAssertTrue(any("media-video", in: app).waitForExistence(timeout: 10), "the player did not come back")
        XCTAssertTrue(floatingWindow.waitForNonExistence(timeout: 10))
    }

    /// A list goes on while its video floats: the next video plays in the
    /// same window, and restoring shows it. (Sound alone next is
    /// `testSoundAloneBringsThePlayerBack`.)
    func testAListGoesOnWhileItFloats() async throws {
        try requirePad()
        continueAfterFailure = false
        let seeded = try await seed()
        let app = launch(seeded.library)
        defer { app.terminate() }
        openFolder("Pair", in: app)
        for name in ["Short clip", "Long clip"] { XCTAssertTrue(cell(name, in: app).waitForExistence(timeout: 10)) }
        // From the short one to the long one, wrapping round with repeat
        // when the short one is shown last.
        let shortIsLast = cell("Short clip", in: app).frame.minY > cell("Long clip", in: app).frame.minY
        cell("Short clip", in: app).tap()
        XCTAssertTrue(any("media-video", in: app).waitForExistence(timeout: 20))
        if shortIsLast {
            app.buttons["queue-repeat"].tap()
            XCTAssertEqual(app.buttons["queue-repeat"].value as? String, "All", "repeat did not turn on")
        }
        await floatThenPlay(app)

        // Past the end of the short one (20 s), still floating, well before
        // the end of the long one (60 s).
        try await Task.sleep(for: .seconds(26))
        XCTAssertTrue(floatingWindow.exists, "the window closed when the list moved on")
        pressInWindow("Restore fullscreen")
        XCTAssertTrue(app.navigationBars["Long clip"].waitForExistence(timeout: 10),
                      "the list did not move on while floating: shown \(app.navigationBars.firstMatch.identifier)")
        XCTAssertTrue(any("media-video", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(floatingWindow.waitForNonExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(elapsed(app), 2, "the long one did not play on in the window")
        snap("list-moved-on")
    }

    /// Reaching sound alone from the last video brings the player back.
    func testSoundAloneBringsThePlayerBack() async throws {
        try requirePad()
        continueAfterFailure = false
        let seeded = try await seed()
        let app = launch(seeded.library)
        defer { app.terminate() }
        openFolder(in: app)
        let names = ["Clip one", "Clip two", "Clip three talk"]
        for name in names { XCTAssertTrue(cell(name, in: app).waitForExistence(timeout: 10)) }
        let order = names.sorted { cell($0, in: app).frame.minY < cell($1, in: app).frame.minY }
        let talkPlace = try XCTUnwrap(order.firstIndex(of: "Clip three talk"))
        // The video just before the recording, wrapping round with repeat.
        let before = order[(talkPlace + order.count - 1) % order.count]
        // Repeat is set and the video floated before it plays: a tap waits
        // for the app to settle, which it does not while a video plays.
        let row = cell(before, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(any("media-video", in: app).waitForExistence(timeout: 20))
        app.buttons["queue-repeat"].tap()
        await floatThenPlay(app)
        XCTAssertTrue(app.navigationBars["Clip three talk"].waitForExistence(timeout: 30),
                      "the player did not come back for the recording")
        XCTAssertTrue(any("media-audio", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(floatingWindow.waitForNonExistence(timeout: 10), "the window stayed with nothing to show")
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Pause"),
                                                object: app.buttons["media-play"])
        await fulfillment(of: [playing], timeout: 10)
        snap("sound-brought-back")
    }

    /// Opening another file while a video floats ends the floating one.
    func testOpeningAnotherFileEndsTheFloatingVideo() async throws {
        try requirePad()
        continueAfterFailure = false
        let seeded = try await seed()
        let app = launch(seeded.library)
        defer { app.terminate() }
        openAllDocuments(in: app)
        openAndPlay("Harbour clip", in: app)
        await float(app)
        openFolder(in: app)
        cell("Clip three talk", in: app).tap()
        XCTAssertTrue(any("media-audio", in: app).waitForExistence(timeout: 20))
        XCTAssertTrue(floatingWindow.waitForNonExistence(timeout: 10), "two things play at once")
        app.buttons["file-preview-done"].tap()
        XCTAssertFalse(floatingWindow.exists)
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        try requirePad()
        continueAfterFailure = false
        let seeded = try await seed()
        for (language, label) in [("fr", "Image dans l’image"), ("es", "Imagen dentro de imagen")] {
            let app = launch(seeded.library, language: language)
            openAllDocuments(in: app)
            openAndPlay("Harbour clip", in: app)
            let pip = app.buttons["media-pip"]
            XCTAssertTrue(pip.waitForExistence(timeout: 10))
            XCTAssertEqual(pip.label, label)
            snap("player-\(language)")
            app.terminate()
        }
    }
}
