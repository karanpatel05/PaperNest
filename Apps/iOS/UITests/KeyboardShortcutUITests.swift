import CoreGraphics
import XCTest
import PaperTackCore
import PaperTackStore

/// Found in the accessibility pass (2026-12-04): on iPhone and iPad, UIKit's
/// own File ▸ Open… took ⌘O from Import…, so a hardware keyboard's ⌘O did
/// nothing. Import… is ⌥⌘O there (owner, 2026-12-04); the Mac keeps ⌘O.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class KeyboardShortcutUITests: XCTestCase {
    private func launch() async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papertack-keyboard-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 612, height: 792), content: .template(.lined))]
        _ = try await store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    func testOptionCommandOOpensImport() async throws {
        let app = try await launch()
        defer { app.terminate() }
        XCTAssertTrue(app.descendants(matching: .any)["home-profile"].firstMatch.waitForExistence(timeout: 30), "no Home")
        let cancel = app.buttons["Cancel"]
        XCTAssertFalse(cancel.exists, "Home already shows a Cancel button")
        app.typeKey("o", modifierFlags: [.command, .option])
        // The importer is the system's file picker, another process: it can
        // take a while to come up the first time.
        XCTAssertTrue(cancel.waitForExistence(timeout: 20), "⌥⌘O did not open Import")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "import-from-the-keyboard"; shot.lifetime = .keepAlways; add(shot)
    }
}
