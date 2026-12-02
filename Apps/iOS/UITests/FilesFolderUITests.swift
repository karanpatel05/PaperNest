import XCTest
import PaperTackCore
import PaperTackStore

/// PaperTack's folder in the Files app, end to end on the Simulator: files
/// put in the app's real Documents folder (found from the test runner by the
/// app's container metadata) arrive in the library's Inbox while the app is
/// open, and Settings' Show in Files opens the Files app at that folder.
/// Run on a simulator no other session is testing on. Screenshots:
/// `/tmp/pn-files-shots`.
@MainActor final class FilesFolderUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func emptyLibrary() throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/papertack-files-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        _ = try LibraryStore(directory: library)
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

    /// Settings, scrolled to the Files App section; its Show in Files button.
    private func filesFolderSettings(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // Into the library for its Settings button. Home redraws as files
        // arrive, which can swallow a tap, so it is tried again.
        let seeAll = app.buttons["home-see-all"]
        let gear = app.buttons["library-settings"]
        for _ in 0..<3 where !gear.exists {
            guard seeAll.waitForExistence(timeout: 10) else { break }
            for _ in 0..<8 where !seeAll.isHittable { app.swipeUp() }
            seeAll.tap()
            _ = gear.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(gear.exists, "no Settings button", file: file, line: line)
        gear.tap()
        // Settings' lower rows are made only once scrolled to.
        let show = app.buttons["settings-files-folder-show"]
        _ = app.navigationBars.firstMatch.waitForExistence(timeout: 10)
        for _ in 0..<12 where !(show.exists && show.isHittable) { app.swipeUp() }
        XCTAssertTrue(show.exists, "no Show in Files in Settings", file: file, line: line)
        return show
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-files-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// The app's Documents folder: its data container sits beside this
    /// runner's, named in each container's metadata.
    private func appDocuments(file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        let runner = Bundle.main.bundleIdentifier ?? ""
        let appID = runner.components(separatedBy: ".uitests").first ?? runner
        let applications = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        for container in (try? FileManager.default.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? [] {
            let metadata = container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            if (NSDictionary(contentsOf: metadata)?["MCMMetadataIdentifier"] as? String) == appID {
                return container.appendingPathComponent("Documents", isDirectory: true)
            }
        }
        throw XCTSkip("the app's container (\(appID)) is not reachable from the runner here")
    }

    /// Empties the Documents folder of earlier runs' files, the system's
    /// Inbox aside.
    private func clear(_ documents: URL) {
        for entry in (try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []
        where entry.lastPathComponent != "Inbox" {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    /// Writes a file dated a minute ago: it has finished arriving.
    private func put(_ data: Data, named name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: url.path)
    }

    private func waitForHome(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let home = app.buttons["home-see-all"]
        let sidebar = app.descendants(matching: .any)["sidebar-home"].firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !home.exists, !sidebar.exists { usleep(250_000) }
        XCTAssertTrue(home.exists || sidebar.exists, "the library did not open", file: file, line: line)
    }

    /// The Inbox's items and its folders' items by name, once `ready` says so.
    private func inbox(_ library: URL, until ready: @escaping ([String: [String]]) -> Bool) async throws -> [String: [String]] {
        let store = try LibraryStore(directory: library)
        var seen: [String: [String]] = [:]
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            seen = ["": try await store.items(in: .folder(.inbox)).map(\.item.name).sorted()]
            for folder in try await store.folders() where folder.parentID == .inbox {
                seen[folder.name] = try await store.items(in: .folder(folder.id)).map(\.item.name).sorted()
            }
            if ready(seen) { return seen }
            try await Task.sleep(for: .milliseconds(500))
        }
        return seen
    }

    func testWhatIsPutInTheFolderArrivesInTheInbox() async throws {
        continueAfterFailure = false
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        waitForHome(app)
        let documents = try appDocuments()
        clear(documents)
        try put(SyntheticDocuments.textPDF(pages: ["Harbour report"]), named: "Harbour report.pdf", in: documents)
        try put(Data("Minutes: the nets came in full.\n".utf8), named: "minutes.txt", in: documents)
        try put(SyntheticDocuments.textPDF(pages: ["Receipt"]), named: "Receipt.pdf",
                in: documents.appendingPathComponent("Taxes 2026"))

        let arrived = try await inbox(library) { seen in
            seen[""] == ["Harbour report", "minutes"] && seen["Taxes 2026"] == ["Receipt"]
        }
        XCTAssertEqual(arrived[""], ["Harbour report", "minutes"], "\(arrived)")
        XCTAssertEqual(arrived["Taxes 2026"], ["Receipt"], "\(arrived)")
        let left = (try? FileManager.default.contentsOfDirectory(atPath: documents.path))?.filter { $0 != "Inbox" }.sorted()
        XCTAssertEqual(left, ["minutes.txt"], "the PDF and the emptied folder should have gone; the text file stays")
        XCTAssertTrue(app.buttons["home-see-all"].exists || app.descendants(matching: .any)["sidebar-home"].firstMatch.exists,
                      "a background drop took the app away from Home")
        snap(app, "after-drop")

        // Back to the front: nothing is added twice.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        app.activate()
        try await Task.sleep(for: .seconds(4))
        let again = try await inbox(library) { _ in true }
        XCTAssertEqual(again[""], ["Harbour report", "minutes"], "something was added again: \(again)")
    }

    func testShowInFilesOpensPaperTacksFolder() async throws {
        continueAfterFailure = false
        let library = try emptyLibrary()
        let app = launch(library)
        defer { app.terminate() }
        waitForHome(app)
        let documents = try appDocuments()
        clear(documents)
        try put(Data("Minutes: the nets came in full.\n".utf8), named: "minutes.txt", in: documents)
        _ = try await inbox(library) { $0[""] == ["minutes"] }

        let show = filesFolderSettings(app)
        XCTAssertTrue(app.staticTexts["settings-files-folder-explain"].exists)
        snap(app, "settings")
        show.tap()

        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        // The Files app's first launch can be slow.
        XCTAssertTrue(files.wait(for: .runningForeground, timeout: 30), "the Files app did not open")
        let named = files.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "minutes")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 15), "the Files app does not show PaperTack's folder with its file")
        snap(files, "files-app")
        files.terminate()
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let library = try emptyLibrary()
        for (language, label) in [("fr", "Afficher dans Fichiers"), ("es", "Mostrar en Archivos")] {
            let app = launch(library, language: language)
            waitForHome(app)
            let show = filesFolderSettings(app)
            XCTAssertEqual(show.label, label)
            XCTAssertTrue(app.staticTexts["settings-files-folder-explain"].exists)
            snap(app, "settings-\(language)")
            app.terminate()
        }
    }
}
