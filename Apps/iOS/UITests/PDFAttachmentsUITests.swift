import XCTest
import PaperNestCore
import PaperNestStore

/// Document Tools → Attachments: the files inside a PDF listed with where
/// they are attached, one opened in the system preview and one added to the
/// library and read back, a PDF with none saying so, and the screen in French
/// and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class PDFAttachmentsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-attachments-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private let report = SyntheticDocuments.attachmentsPDF(pages: ["Quarterly report", "Appendix"], attachments: [
        SyntheticAttachment(Data("name,total\nA,12\nB,30\n".utf8), name: "totals.csv", description: "Quarter totals",
                            mimeType: "text/csv", compressed: true),
        SyntheticAttachment(Data("Bring the receipts.".utf8), name: "notes.txt", description: "See the notes", page: 1),
    ])

    private func open(_ data: Data, language: String = "en") async throws -> (XCUIApplication, LibraryStore) {
        let directory = URL(fileURLWithPath: "/tmp/papernest-attachments-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Report.pdf")
        _ = try await store.createItem(kind: .document, name: "Report", pages: (0..<2).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Report",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store)
    }

    /// Opens Document Tools → Attachments; returns the tool's label as shown.
    @discardableResult
    private func openAttachments(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> String {
        let tool = app.buttons["utilities-attachments"]
        app.revealInDocumentTools(tool, file: file, line: line)
        let label = tool.label
        tool.tap()
        return label
    }

    private func waitFor(_ what: String, timeout: TimeInterval = 10, _ condition: () async throws -> Bool) async rethrows {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await condition() { break }
            try? await Task.sleep(for: .milliseconds(150))
        }
        let met = try await condition()
        XCTAssertTrue(met, what)
    }

    func testAttachmentsAreListedOpenedAndAddedToTheLibrary() async throws {
        let (app, store) = try await open(report)
        defer { app.terminate() }
        openAttachments(app)

        let first = app.buttons["attachment-row-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 10), "no attachments listed")
        XCTAssertTrue(first.label.contains("totals.csv") && first.label.contains("Attached to the file"), "row: \(first.label)")
        let second = app.buttons["attachment-row-1"]
        XCTAssertTrue(second.label.contains("notes.txt") && second.label.contains("Page 2"), "row: \(second.label)")
        snap(app, "list")

        // Opened in the system preview.
        first.tap()
        let openButton = app.buttons["attachment-open"]
        XCTAssertTrue(openButton.waitForExistence(timeout: 10), "the file was not written out")
        XCTAssertTrue(app.staticTexts["attachment-description"].label.contains("Quarter totals"))
        openButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["attachment-preview"].waitForExistence(timeout: 10), "no preview")
        snap(app, "preview")
        app.buttons["attachment-preview-done"].tap()
        XCTAssertTrue(openButton.waitForExistence(timeout: 5))

        // Added to the library, beside the document.
        let before = try await store.items(in: .all).count
        let add = app.buttons["attachment-add"]
        add.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND value == %@", "attachment-add",
                                                       "Added to Library")).firstMatch.waitForExistence(timeout: 10),
                      "Add to Library did not say it was done")
        try await waitFor("nothing was added to the library") { try await store.items(in: .all).count == before + 1 }
        snap(app, "added")
    }

    func testAPDFWithoutAttachmentsSaysSo() async throws {
        let (app, _) = try await open(SyntheticDocuments.textPDF(pages: ["Plain", "Pages"]))
        defer { app.terminate() }
        openAttachments(app)
        XCTAssertTrue(app.descendants(matching: .any)["attachments-empty"].waitForExistence(timeout: 10),
                      "no empty state for a PDF with no attachments")
        app.buttons["attachments-done"].tap()
    }

    func testAttachmentsReadInFrenchAndSpanish() async throws {
        for (language, tool, page) in [("fr", "Pièces jointes", "Page 2"), ("es", "Adjuntos", "Página 2")] {
            let (app, _) = try await open(report, language: language)
            XCTAssertEqual(openAttachments(app), tool, language)
            let row = app.buttons["attachment-row-1"]
            XCTAssertTrue(row.waitForExistence(timeout: 10), "\(language): no attachments listed")
            XCTAssertTrue(row.label.contains(page), "\(language): \(row.label)")
            XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX, "\(language): off the screen")
            snap(app, "list-\(language)")
            app.terminate()
        }
    }
}
