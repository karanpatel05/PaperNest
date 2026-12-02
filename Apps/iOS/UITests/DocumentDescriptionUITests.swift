import CoreGraphics
import XCTest
import PaperTackCore
import PaperTackStore

/// A document's description typed in Document Properties: Done keeps it in
/// the library, the sheet shows it when opened again, and it is still there
/// after the app is relaunched.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class DocumentDescriptionUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-description-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Waits up to `seconds` for `condition`, stopping as soon as it holds.
    @discardableResult
    private func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            usleep(250_000)
        }
        return true
    }

    private func launch(_ directory: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Lease", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.images["document-page-image"].waitForExistence(timeout: 30), "the notebook did not open")
        return app
    }

    private func openProperties(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lease")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no title menu", file: file, line: line)
        title.tap()
        let entry = app.buttons["Properties…"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "no Properties… in the title menu", file: file, line: line)
        entry.tap()
        XCTAssertTrue(app.navigationBars["Document Properties"].waitForExistence(timeout: 10), "no Document Properties",
                      file: file, line: line)
    }

    private func field(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.textFields.matching(identifier: id).firstMatch
    }

    private func type(_ text: String, into id: String, in app: XCUIApplication) {
        let element = field(id, in: app)
        XCTAssertTrue(element.waitForExistence(timeout: 5), "no field \(id)")
        element.tap()
        element.typeText(text)
    }

    private func value(_ id: String, in app: XCUIApplication) -> String? { field(id, in: app).value as? String }

    func testADescriptionTypedIsKeptAndComesBackAfterARelaunch() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papertack-description-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let item: PaperTackCore.LibraryItem
        do {
            let store = try LibraryStore(directory: directory)
            item = try await store.createItem(kind: .notebook, name: "Lease", pages: [
                .init(sourceSize: CGSize(width: 612, height: 792), content: .template(.blank)),
            ], assets: [])
        }
        let app = launch(directory)
        defer { app.terminate() }
        openProperties(app)
        XCTAssertEqual(field("properties-edit-title", in: app).placeholderValue, "Lease", "the title's prompt is not the document's name")
        type("Bail 2026", into: "properties-edit-title", in: app)
        type("Ana Ruiz", into: "properties-edit-author", in: app)
        type("lease, 2026", into: "properties-edit-keywords", in: app)
        snap(app, "typed")
        app.buttons["properties-done"].tap()
        XCTAssertTrue(app.navigationBars["Document Properties"].waitForNonExistence(timeout: 10), "the sheet stayed open")

        // In the library, as typed.
        let store = try LibraryStore(directory: directory)
        var kept = DocumentInfo()
        for _ in 0..<20 {
            kept = try await store.documentInfo(of: item.id)
            if !kept.isEmpty { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertEqual(kept, DocumentInfo(title: "Bail 2026", author: "Ana Ruiz", keywords: ["lease", "2026"]))

        // Shown again when the sheet opens.
        openProperties(app)
        XCTAssertTrue(wait(5) { value("properties-edit-title", in: app) == "Bail 2026" },
                      "title: \(String(describing: value("properties-edit-title", in: app)))")
        XCTAssertEqual(value("properties-edit-author", in: app), "Ana Ruiz")
        app.buttons["properties-done"].tap()
        XCTAssertTrue(app.navigationBars["Document Properties"].waitForNonExistence(timeout: 10))

        // And after a relaunch.
        app.terminate()
        let again = launch(directory)
        openProperties(again)
        XCTAssertTrue(wait(5) { value("properties-edit-title", in: again) == "Bail 2026" },
                      "after a relaunch: \(String(describing: value("properties-edit-title", in: again)))")
        XCTAssertEqual(value("properties-edit-keywords", in: again), "lease, 2026")
        snap(again, "relaunched")
    }
}
