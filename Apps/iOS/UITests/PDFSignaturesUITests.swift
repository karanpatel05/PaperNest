import XCTest
import PaperNestCore
import PaperNestStore

/// Document Tools → Signatures on signed PDFs made on the device: an intact
/// signature from a signer this device does not know, a file changed after
/// signing, an unsigned PDF, and the screen in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class PDFSignaturesUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-signatures-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func open(_ data: Data, language: String = "en") async throws -> XCUIApplication {
        let directory = URL(fileURLWithPath: "/tmp/papernest-signatures-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Contract.pdf")
        _ = try await store.createItem(kind: .document, name: "Contract", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Contract",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return app
    }

    /// Opens Document Tools → Signatures; returns the tool's label.
    @discardableResult
    private func openSignatures(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> String {
        let tool = app.buttons["utilities-signatures"]
        app.revealInDocumentTools(tool, file: file, line: line)
        let label = tool.label
        tool.tap()
        return label
    }

    private func row(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["signature-row-0"]
    }

    func testAnIntactSignatureFromAnUnknownSigner() async throws {
        let app = try await open(try SyntheticSignatures.signedPDF().data)
        defer { app.terminate() }
        openSignatures(app)
        let signature = row(app)
        XCTAssertTrue(signature.waitForExistence(timeout: 15), "no signature listed")
        XCTAssertTrue(signature.label.contains("Ana Lopez"), signature.label)
        XCTAssertTrue(signature.label.contains("Unchanged since it was signed"), signature.label)
        XCTAssertTrue(signature.label.contains("Reason: Approved"), signature.label)
        XCTAssertFalse(signature.label.contains("Valid:"), "an unknown signer is not shown as valid")
        snap(app, "unconfirmed")
        app.buttons["signatures-done"].tap()
    }

    func testAFileChangedAfterSigningIsNotValid() async throws {
        let app = try await open(try SyntheticSignatures.signedPDF(tamper: .changeAByte).data)
        defer { app.terminate() }
        openSignatures(app)
        let signature = row(app)
        XCTAssertTrue(signature.waitForExistence(timeout: 15), "no signature listed")
        XCTAssertTrue(signature.label.contains("Not valid"), signature.label)
        snap(app, "invalid")
    }

    func testAnUnsignedPDFHasNone() async throws {
        let app = try await open(SyntheticDocuments.textPDF(pages: ["Plain"]))
        defer { app.terminate() }
        openSignatures(app)
        XCTAssertTrue(app.descendants(matching: .any)["signatures-empty"].waitForExistence(timeout: 15),
                      "no empty state for an unsigned PDF")
    }

    func testSignaturesInFrenchAndSpanish() async throws {
        let signed = try SyntheticSignatures.signedPDF().data
        for (language, tool, verdict) in [("fr", "Signatures", "Inchangé depuis la signature"),
                                          ("es", "Firmas", "Sin cambios desde que se firmó")] {
            let app = try await open(signed, language: language)
            XCTAssertEqual(openSignatures(app), tool, language)
            let signature = row(app)
            XCTAssertTrue(signature.waitForExistence(timeout: 15), "\(language): no signature listed")
            XCTAssertTrue(signature.label.contains(verdict), "\(language): \(signature.label)")
            XCTAssertLessThanOrEqual(signature.frame.maxX, app.frame.maxX, "\(language): off the screen")
            snap(app, "list-\(language)")
            app.terminate()
        }
    }
}
