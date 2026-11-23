import XCTest
import PaperNestCore
import PaperNestStore

/// A file sent from another app, received as the app receives one. The
/// system's own hand-over ("Open in PaperNest", the share sheet, AirDrop)
/// cannot be driven from a test, so the DEBUG seam `-PaperNestDebugReceive`
/// hands the file to the same code instead; from there on it is the real app.
/// Removing the copies iOS makes in Documents/Inbox is covered by
/// `ReceivedFilesWorkflowTests` (a test cannot put files there).
@MainActor final class ReceivedFilesUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testASentPDFOpensAndIsKeptInTheInbox() async throws {
        continueAfterFailure = false
        let base = URL(fileURLWithPath: "/tmp/papernest-received-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        _ = try await store.createItem(kind: .notebook, name: "Already here", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let sent = base.appendingPathComponent("Quarterly report.pdf")
        try SyntheticDocuments.textPDF(pages: ["Quarterly report", "Second page"]).write(to: sent)

        for language in ["en", "fr"] {
            let app = XCUIApplication()
            app.launchArguments = ["-PaperNestLibraryPath", library.path, "-PaperNestDebugSkipWelcome", "YES",
                                   "-PaperNestDebugReceive", sent.path, "-AppleLanguages", "(\(language))"]
            app.launch()
            let page = app.descendants(matching: .any)["document-page-image"].firstMatch
            XCTAssertTrue(page.waitForExistence(timeout: 30), "\(language): the sent PDF did not open")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "\(isPad ? "ipad" : "iphone")-received-\(language)"
            shot.lifetime = .keepAlways
            add(shot)
            app.terminate()
        }

        // Read back from disk, in this process: both arrivals are in the one
        // Inbox, named in the language it was made in, and the sender's file
        // is where it was.
        let reopened = try LibraryStore(directory: library)
        let inbox = try await reopened.folders().filter { $0.id == .inbox }
        XCTAssertEqual(inbox.map(\.name), ["Inbox"])
        let received = try await reopened.items(in: .folder(.inbox))
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received.allSatisfy { $0.item.kind == .document })
        let atTheTop = try await reopened.items(in: .folder(nil))
        XCTAssertEqual(atTheTop.map(\.item.name), ["Already here"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: sent.path), "the sender's file was removed")
    }
}
