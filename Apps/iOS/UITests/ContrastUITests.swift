import CoreGraphics
import XCTest
import PaperTackCore
import PaperTackStore

/// Found in the accessibility pass (2026-12-04): the Files tab's Folders
/// header, in the list's own grey, measured about 3.3:1. It now uses
/// `Theme.secondaryText`, and Xcode's contrast audit must not flag it.
///
/// Profile's note had the same fix (3.1:1 → 5.85:1, measured on the
/// screenshot), but on Profile the audit flags text that passes, its Settings
/// row at 15:1 among it, so it cannot judge there. `DesignTokenTests` keeps
/// the colour readable and the use of `.secondary` from growing.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class ContrastUITests: XCTestCase {
    private func launch() async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papertack-contrast-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        _ = try await store.createFolder(named: "Coursework")
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    /// The labels among `labels` that the contrast audit flags on screen now.
    private func flagged(_ labels: Set<String>, in app: XCUIApplication) throws -> [String] {
        var found: [String] = []
        try app.performAccessibilityAudit(for: .contrast) { issue in
            if let label = issue.element?.label, labels.contains(label) { found.append(label) }
            return true // other flags are judged in TEST_MATRIX, most on text behind a sheet or the tab bar
        }
        return found
    }

    func testTheFilesTabsFoldersHeaderIsReadable() async throws {
        if UIDevice.current.userInterfaceIdiom == .pad {
            throw XCTSkip("The Folders header is the phone's Files tab; an iPad has its sidebar instead.")
        }
        let app = try await launch()
        defer { app.terminate() }
        let files = app.descendants(matching: .any)["home-files"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 30), "no Files tab")
        files.tap()
        XCTAssertTrue(app.staticTexts["Folders"].waitForExistence(timeout: 10), "no Folders header")
        XCTAssertEqual(try flagged(["Folders"], in: app), [], "the Folders header fails contrast")
    }
}
