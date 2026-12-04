import CoreGraphics
import XCTest
import PaperTackCore
import PaperTackStore

/// Found in the accessibility pass (2026-12-04): Home's recent documents and
/// the library's documents each had a menu labelled only "More", so VoiceOver
/// read a row of identical buttons. Each now names its document, as Home's
/// grid already did ("More, Biology").
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class VoiceOverLabelsUITests: XCTestCase {
    private func library() async throws -> URL {
        let directory = URL(fileURLWithPath: "/tmp/papertack-voiceover-labels-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 612, height: 792), content: .template(.lined))]
        _ = try await store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        _ = try await store.createItem(kind: .notebook, name: "Art History", pages: page, assets: [])
        return directory
    }

    private func launch(_ directory: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    private func plainMore(in app: XCUIApplication) -> Int {
        app.buttons.matching(NSPredicate(format: "label == %@", "More")).count
    }

    func testEachDocumentsMoreMenuSaysWhichDocument() async throws {
        let app = launch(try await library())
        defer { app.terminate() }
        for name in ["Biology", "Art History"] {
            XCTAssertTrue(app.buttons["More, \(name)"].waitForExistence(timeout: 30), "Home: no More menu for \(name)")
        }
        XCTAssertEqual(plainMore(in: app), 0, "Home still has a menu labelled only More")

        // The phone's Notes tab; an iPad has Notes in its sidebar instead.
        let notes = UIDevice.current.userInterfaceIdiom == .pad
            ? app.descendants(matching: .any)["sidebar-notes"].firstMatch : app.buttons["home-notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10), "no Notes")
        notes.tap()
        let more = app.buttons.matching(identifier: "item-more")
        XCTAssertTrue(more.firstMatch.waitForExistence(timeout: 10), "Notes: no item menus")
        let labels = Set(more.allElementsBoundByIndex.map(\.label))
        XCTAssertEqual(labels, ["More, Biology", "More, Art History"], "Notes: the item menus are \(labels)")
    }
}
