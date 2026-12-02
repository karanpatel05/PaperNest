import XCTest
import PaperTackCore
import PaperTackStore

/// Automatic backup in Settings: choosing Weekly backs up at once (none yet),
/// Back Up Now adds another, a relaunch does not add one before it is due,
/// and the section in French and Spanish. The folder is set by a debug launch
/// argument: the system folder picker is not the app's to test.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class AutoBackupUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-autobackup-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A library with one notebook, and an empty folder for the backups.
    private func prepare() async throws -> (library: URL, folder: URL) {
        let id = UUID().uuidString
        let library = URL(fileURLWithPath: "/tmp/papertack-autobackup-\(id)")
        let folder = URL(fileURLWithPath: "/tmp/papertack-autobackup-folder-\(id)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: library)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try LibraryStore(directory: library)
        _ = try await store.createItem(kind: .notebook, name: "Lecture Notes", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        return (library, folder)
    }

    private func launch(_ library: URL, folder: URL, language: String = "en", reset: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugBackupFolder", folder.path,
                               "-PaperTackDebugResetAutoBackup", reset ? "YES" : "NO",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    /// Settings, scrolled until Back Up Now can be tapped.
    private func backupSettings(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let seeAll = app.buttons["home-see-all"]
        let gear = app.buttons["library-settings"]
        for _ in 0..<3 where !gear.exists {
            guard seeAll.waitForExistence(timeout: 15) else { break }
            for _ in 0..<8 where !seeAll.isHittable { app.swipeUp() }
            seeAll.tap()
            _ = gear.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(gear.exists, "no Settings button", file: file, line: line)
        gear.tap()
        let now = app.buttons["auto-backup-now"]
        _ = app.navigationBars.firstMatch.waitForExistence(timeout: 10)
        for _ in 0..<12 where !(now.exists && now.isHittable) { app.swipeUp() }
        XCTAssertTrue(now.exists, "no Back Up Now in Settings", file: file, line: line)
        return now
    }

    /// Drags the list down a little at a time until `element`, above what is
    /// on screen, can be tapped: a Form's rows exist only once on screen.
    /// Short, slow drags from the middle, so the sheet itself is not pulled.
    private func revealAbove(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        for _ in 0..<10 where !(element.exists && element.isHittable) {
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 150)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    private func option(_ raw: String, _ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "auto-backup-\(raw)", label)).firstMatch
    }

    private func zips(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".zip") }.sorted()
    }

    private func waitForZips(_ count: Int, in folder: URL) -> [String] {
        for _ in 0..<150 where zips(in: folder).count < count { usleep(200_000) }
        return zips(in: folder)
    }

    func testWeeklyBacksUpAtOnceBackUpNowAddsOneAndARelaunchWaits() async throws {
        let (library, folder) = try await prepare()
        let app = launch(library, folder: folder)
        let now = backupSettings(app)
        let folderRow = app.descendants(matching: .any)["auto-backup-folder"].firstMatch
        let folderText = "\(folderRow.label) \(folderRow.value as? String ?? "")"
        XCTAssertTrue(folderRow.exists && folderText.contains(folder.lastPathComponent),
                      "the folder row does not name the folder: \(folderText)")
        XCTAssertTrue(zips(in: folder).isEmpty, "a backup was made while automatic backup was off")
        snap(app, "off")

        // Weekly, with no backup yet: one is due, and made straight away.
        let header = app.staticTexts["Automatic Backup"]
        revealAbove(header, in: app)
        XCTAssertTrue(header.exists, "no Automatic Backup section")
        let weekly = option("weekly", "Weekly", in: app)
        XCTAssertTrue(weekly.isHittable, "no Weekly row")
        snap(app, "choosing")
        weekly.tap()
        var made = waitForZips(1, in: folder)
        XCTAssertEqual(made.count, 1, "choosing Weekly did not back up")
        XCTAssertTrue(made.first?.hasPrefix("PaperTack Backup ") == true, "\(made)")
        let status = app.descendants(matching: .any)["auto-backup-status"].firstMatch
        for _ in 0..<50 where !status.label.contains("Last backup") { usleep(200_000) }
        XCTAssertTrue(status.label.contains("Last backup"), "the status does not say when: \(status.label)")
        snap(app, "weekly")

        // Back Up Now: another, whatever the schedule.
        for _ in 0..<6 where !now.isHittable { app.swipeUp() }
        now.tap()
        made = waitForZips(2, in: folder)
        XCTAssertEqual(made.count, 2, "Back Up Now made no backup")

        // Relaunched within the week: nothing new.
        app.terminate()
        let again = launch(library, folder: folder, reset: false)
        defer { again.terminate() }
        XCTAssertTrue(again.buttons["home-see-all"].waitForExistence(timeout: 30) || again.buttons["library-settings"].exists)
        sleep(5)
        XCTAssertEqual(zips(in: folder).count, 2, "a relaunch backed up again before a week had passed")
        let nowAgain = backupSettings(again)
        XCTAssertTrue(nowAgain.exists)
        let kept = again.descendants(matching: .any)["auto-backup-status"].firstMatch
        XCTAssertTrue(kept.label.contains("Last backup"), "the last backup was forgotten: \(kept.label)")
    }

    func testTheSectionInFrenchAndSpanish() async throws {
        let (library, folder) = try await prepare()
        for (language, title, button) in [("fr", "Sauvegarde automatique", "Sauvegarder maintenant"),
                                          ("es", "Respaldo automático", "Respaldar ahora")] {
            let app = launch(library, folder: folder, language: language)
            let now = backupSettings(app)
            XCTAssertEqual(now.label, button, language)
            let header = app.staticTexts[title]
            revealAbove(header, in: app)
            XCTAssertTrue(header.exists, "\(language): no \(title) section")
            for id in ["auto-backup-choose-folder"] {
                let element = app.buttons[id]
                XCTAssertLessThanOrEqual(element.frame.maxX, app.frame.maxX, "\(language): \(id) runs off the screen")
            }
            snap(app, "settings-\(language)")
            app.terminate()
        }
        XCTAssertTrue(zips(in: folder).isEmpty, "looking at the section made a backup")
    }
}
