import XCTest
import PaperTackCore
import PaperTackStore

/// Owner, 2026-12-04: "Add the hook". With `-PaperTackDebugFullDisk YES` the
/// app behaves as on a full disk (`DebugFullDisk`): import, export and Back Up
/// Now each fail, and each screen says there is not enough space. This checks
/// the words on screen in English, French and Spanish, against the app's own
/// `Localizable.strings`, and saves a screenshot of each to
/// `/tmp/pn-full-disk-shots` for a look at the layout.
///
/// The failures themselves, on a real disk that fills, are proved on the Mac
/// (`Tests/PaperTackUITests/RecoveryTests`).
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class FullDiskUITests: XCTestCase {
    private static let languages = ["en", "fr", "es"]
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The checkout this file was built from: the strings are read from there.
    private static let checkout = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// `key` in `language`, as the app has it.
    private func text(_ key: String, _ language: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let url = Self.checkout.appendingPathComponent("Sources/PaperTackUI/Resources/\(language).lproj/Localizable.strings")
        let table = (try? Data(contentsOf: url))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: String] } ?? [:]
        guard let value = table[key] else {
            XCTFail("no \(key) in \(url.path)", file: file, line: line)
            return key
        }
        return value
    }

    private func temporary(_ name: String) -> URL {
        let url = URL(fileURLWithPath: "/tmp/papertack-fulldisk-\(name)-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func launch(_ library: URL, _ language: String, _ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugFullDisk", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"] + extra
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-full-disk-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A file imported as the picker hands one over: refused, and the alert
    /// names it and says there is not enough space. Nothing is added.
    func testImportSaysTheDiskIsFull() throws {
        let files = temporary("source")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let source = files.appendingPathComponent("Lease.pdf")
        try SyntheticDocuments.textPDF(pages: ["Lease"]).write(to: source)
        for language in Self.languages {
            let app = launch(temporary("library"), language, ["-PaperTackDebugImportFile", source.path])
            let save = app.buttons["import-location-save"]
            XCTAssertTrue(save.waitForExistence(timeout: 30), "\(language): no destination sheet")
            save.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 30), "\(language): no alert")
            let title = text("error.import.title", language).replacingOccurrences(of: "%@", with: "Lease.pdf")
            XCTAssertTrue(alert.staticTexts[title].exists, "\(language): the alert's title is not \(title)")
            let message = text("error.import.noSpace", language)
            XCTAssertTrue(alert.staticTexts[message].exists, "\(language): the alert does not say \(message)")
            snap(app, "import-\(language)")
            app.terminate()
        }
    }

    /// Export, Copy: the sheet says there is not enough space to write it.
    func testExportSaysTheDiskIsFull() async throws {
        let library = temporary("library")
        let store = try LibraryStore(directory: library)
        let report = try store.assets.store(SyntheticDocuments.textPDF(pages: ["The quarterly report"]),
                                            kind: .pdf, originalFilename: "Report.pdf")
        _ = try await store.createItem(kind: .document, name: "Report", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(report.id, index: 0)),
        ], assets: [report])
        for language in Self.languages {
            let app = launch(library, language, ["-PaperTackDebugOpenItem", "Report", "-PaperTackDebugShowExport", "YES"])
            let copy = app.buttons["export-destination-copy"].firstMatch
            XCTAssertTrue(copy.waitForExistence(timeout: 30), "\(language): the export sheet did not open")
            copy.tap()
            let failed = app.descendants(matching: .any)["export-failed"].firstMatch
            XCTAssertTrue(failed.waitForExistence(timeout: 30), "\(language): the export did not fail")
            XCTAssertEqual(failed.label, text("export.noSpace", language), "\(language)")
            XCTAssertFalse(app.descendants(matching: .any)["export-copied"].exists, "\(language): it says copied")
            snap(app, "export-\(language)")
            app.terminate()
        }
    }

    /// Settings, Back Up Now into a chosen folder: the status says the backup
    /// could not be saved for want of space, and nothing is in the folder.
    func testBackUpNowSaysTheDiskIsFull() async throws {
        let library = temporary("library")
        let folder = temporary("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try LibraryStore(directory: library)
        _ = try await store.createItem(kind: .notebook, name: "Lecture Notes", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        for language in Self.languages {
            let app = launch(library, language, ["-PaperTackDebugBackupFolder", folder.path,
                                                 "-PaperTackDebugResetAutoBackup", "YES"])
            let now = backUpNow(app, language)
            now.tap()
            let message = text("autoBackup.noSpace", language)
            let status = app.descendants(matching: .any)["auto-backup-status"].firstMatch
            for _ in 0..<75 where !(status.exists && status.label.contains(message)) { usleep(200_000) }
            XCTAssertTrue(status.label.contains(message), "\(language): the status says \(status.label)")
            let written = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            XCTAssertTrue(written.isEmpty, "\(language): something was written: \(written)")
            snap(app, "backup-\(language)")
            app.terminate()
        }
    }

    /// Settings, scrolled until Back Up Now can be tapped (as `AutoBackupUITests`).
    private func backUpNow(_ app: XCUIApplication, _ language: String,
                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let seeAll = app.buttons["home-see-all"]
        let gear = app.buttons["library-settings"]
        for _ in 0..<3 where !gear.exists {
            guard seeAll.waitForExistence(timeout: 15) else { break }
            for _ in 0..<8 where !seeAll.isHittable { app.swipeUp() }
            seeAll.tap()
            _ = gear.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(gear.exists, "\(language): no Settings button", file: file, line: line)
        gear.tap()
        let now = app.buttons["auto-backup-now"]
        _ = app.navigationBars.firstMatch.waitForExistence(timeout: 10)
        for _ in 0..<12 where !(now.exists && now.isHittable) { app.swipeUp() }
        XCTAssertTrue(now.exists, "\(language): no Back Up Now in Settings", file: file, line: line)
        return now
    }
}
