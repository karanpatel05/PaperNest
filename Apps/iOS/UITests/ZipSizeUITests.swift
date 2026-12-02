import XCTest
import PaperTackCore
import PaperTackStore

/// Export as ZIP made smaller: a selection with a scanned page is exported at
/// the original size, then made again at Smallest, and the sheet says what
/// that saved against the original-size archive. In English and French (the
/// four sizes have to fit or stack, not be cut short).
@MainActor final class ZipSizeUITests: XCTestCase {
    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

    private func seed() async throws -> URL {
        let directory = URL(fileURLWithPath: "/tmp/papertack-zipsize-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let raster = SyntheticDocuments.textImage(lines: Array(repeating: "Invoice total 1234 EUR", count: 20),
                                                  width: 1600, height: 2000)
        for (name, data) in [("Scan", SyntheticDocuments.scannedPDF(raster: raster)),
                             ("Letter", SyntheticDocuments.textPDF(pages: ["Dear reader"]))] {
            let asset = try store.assets.store(data, kind: .pdf, originalFilename: "\(name).pdf")
            _ = try await store.createItem(kind: .document, name: name, pages: [
                .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
            ], assets: [asset])
        }
        return directory
    }

    private func launch(_ library: URL, language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    /// All Documents: the sidebar's row on an iPad, Home's Documents on a phone.
    private func openAllDocuments(in app: XCUIApplication, listed: String) {
        let row = app.cells.containing(.any, identifier: "sidebar-documents").firstMatch
        let home = app.buttons["home-documents"], files = app.buttons["home-files"]
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !row.exists, !home.exists, !files.exists { usleep(250_000) }
        if row.exists, row.isHittable { row.tap(); return }
        if home.exists, home.isHittable { home.tap(); return }
        XCTAssertTrue(files.exists, "no way to All Documents")
        files.tap()
        let all = app.staticTexts[listed].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10), "no All Documents under Files")
        all.tap()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(device)-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let folder = URL(fileURLWithPath: "/tmp/pn-zipsize-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(device)-\(name).png"))
    }

    private func exportSmallest(language: String, allDocuments: String, selectAll: String, exportZip: String) async throws {
        let app = launch(try await seed(), language: language)
        defer { app.terminate() }
        openAllDocuments(in: app, listed: allDocuments)
        let select = app.buttons["library-select"]
        XCTAssertTrue(select.waitForExistence(timeout: 15))
        select.tap()
        app.buttons[selectAll].tap()
        app.buttons["selection-actions"].tap()
        let export = app.buttons[exportZip]
        XCTAssertTrue(export.waitForExistence(timeout: 5), "no \(exportZip) in the selection's menu")
        export.tap()
        let status = app.descendants(matching: .any)["bulk-export-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 60), "the original-size archive never became ready")
        XCTAssertFalse(app.descendants(matching: .any)["zip-size-result"].firstMatch.exists,
                       "a comparison at the original size")
        let smallest = app.buttons["zip-size-smallest"]
        XCTAssertTrue(smallest.waitForExistence(timeout: 5))
        smallest.tap()
        let result = app.descendants(matching: .any)["zip-size-result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 90), "no comparison after Smallest")
        XCTAssertTrue(result.label.contains("→"), "Smallest made no smaller archive of a scan: \(result.label)")
        XCTAssertTrue(app.buttons["bulk-export-save"].exists)
        snap("smallest-\(language)")
        app.buttons["zip-size-original"].tap()
        XCTAssertTrue(result.waitForNonExistence(timeout: 60), "a comparison stayed at the original size")
    }

    func testSmallestMakesTheArchiveSmallerAndSaysBy() async throws {
        continueAfterFailure = false
        try await exportSmallest(language: "en", allDocuments: "All Documents", selectAll: "Select All",
                                 exportZip: "Export as ZIP\u{2026}")
    }

    func testTheSizesInFrench() async throws {
        continueAfterFailure = false
        try await exportSmallest(language: "fr", allDocuments: "Tous les documents", selectAll: "Tout sélectionner",
                                 exportZip: "Exporter en ZIP\u{2026}")
    }
}
