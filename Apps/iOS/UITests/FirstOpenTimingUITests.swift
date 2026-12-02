import XCTest
import PaperTackCore
import PaperTackStore

/// How long a document takes to open from Home: the first time after launch,
/// a second time in the same process, and the first time after 25 seconds on
/// Home. Each case prints `FIRST-OPEN <case>: <seconds>` and attaches it.
///
/// Until 2026-11-30 the editor read `dismiss`, which changed dozens of times
/// a second after it was pushed, and re-ran its whole body on each change,
/// from 3 seconds to minutes after an open (see `CloseDocumentAction`).
/// XCUITest's wait for the app to idle lasted as long: 668 s once, in a
/// Release build while the Mac's load average was between 120 and 680. The
/// timings are wall clock and stretch with the Mac's load, so the only limit
/// here is the 180 s the editor has to appear in. Record the numbers in
/// `docs/TEST_MATRIX.md` with the load average.
@MainActor final class FirstOpenTimingUITests: XCTestCase {
    private func makeLibrary(name: String) async throws -> URL {
        let directory = URL(fileURLWithPath: "/tmp/papertack-firstopen-\(UUID())")
        let store = try LibraryStore(directory: directory)
        _ = try await store.createItem(kind: .notebook, name: name, pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))
        ], assets: [])
        return directory
    }

    private func record(_ seconds: TimeInterval, _ what: String) {
        let line = String(format: "FIRST-OPEN %@: %.1f s", what, seconds)
        print(line)
        let note = XCTAttachment(string: line)
        note.name = "first-open-seconds"; note.lifetime = .keepAlways; add(note)
    }

    private func launch(_ directory: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(en)"]
        app.launch()
        return app
    }

    /// Taps the recent row named `name` and returns the seconds until the
    /// editor's Export button exists.
    private func open(_ name: String, in app: XCUIApplication) -> TimeInterval {
        let row = app.descendants(matching: .any)["home-recent"].buttons
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the recent row should be on Home")
        let start = Date()
        row.tap()
        XCTAssertTrue(app.buttons["editor-export"].waitForExistence(timeout: 180), "the editor should open")
        return Date().timeIntervalSince(start)
    }

    func testFirstThenSecondOpenFromHome() async throws {
        continueAfterFailure = false
        let name = "First open"
        let app = launch(try await makeLibrary(name: name))
        defer { app.terminate() }
        record(open(name, in: app), "first open, tapped as soon as Home shows")
        app.buttons["editor-back"].tap()
        record(open(name, in: app), "second open, same process")
    }

    func testFirstOpenAfterTheAppSettles() async throws {
        continueAfterFailure = false
        let name = "Settled open"
        let app = launch(try await makeLibrary(name: name))
        defer { app.terminate() }
        XCTAssertTrue(app.descendants(matching: .any)["home-recent"].waitForExistence(timeout: 60))
        try await Task.sleep(for: .seconds(25))
        record(open(name, in: app), "first open, 25 s after Home shows")
    }
}
