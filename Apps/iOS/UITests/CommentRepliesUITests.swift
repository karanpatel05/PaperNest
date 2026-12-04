import XCTest
import PaperTackCore
import PaperTackStore

/// Replies under a comment, in the app: a reply from the file shown with its
/// author, a reply written, changed and deleted from the comment's editor and
/// read back from the library, and the section in French and Spanish.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class CommentRepliesUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-comment-replies-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// A one-page PDF whose comment already has a reply from Ben, opened.
    private func openReport(language: String = "en") async throws -> (XCUIApplication, LibraryStore, PageID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-replies-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let asset = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Quarterly report"]),
                                           kind: .pdf, originalFilename: "Report.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        let page = try await store.pages(of: item.id)[0].id
        let made = try await store.setPageComment(on: page, replacing: nil, text: "Check the total")
        var comment = try XCTUnwrap(made.after)
        comment.payload = .comment("Check the total", replies: [
            CommentReply(id: "file-1", text: "Agreed, fixed it", author: "Ben",
                         date: Date(timeIntervalSinceReferenceDate: 785_000_000)),
        ])
        try await store.saveObject(comment)
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Report",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : language]
        app.launch()
        XCTAssertTrue(app.buttons["editor-find"].waitForExistence(timeout: 30), "the document did not open")
        return (app, store, page)
    }

    /// Comments → the page's comment → its editor.
    private func openComment(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let comments = app.buttons["editor-comments"]
        app.revealInDocumentTools(comments, file: file, line: line)
        comments.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "comment-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no comment in the list", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.textViews["comment-text"].waitForExistence(timeout: 5), "the comment did not open",
                      file: file, line: line)
    }

    private func replies(_ store: LibraryStore, _ page: PageID) async throws -> [String] {
        try await store.objects(on: page).first?.commentReplies.map(\.text) ?? []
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

    func testAReplyIsWrittenChangedAndDeleted() async throws {
        let (app, store, page) = try await openReport()
        defer { app.terminate() }
        openComment(app)

        // The file's reply, with who wrote it.
        let fromFile = app.buttons["comment-reply-0"]
        XCTAssertTrue(fromFile.exists, "the reply is not under the comment")
        XCTAssertTrue(fromFile.label.contains("Ben") && fromFile.label.contains("Agreed, fixed it"), "reply: \(fromFile.label)")
        XCTAssertEqual(app.buttons["comment-cancel"].label, "Done", "nothing typed is waiting, so the editor is done")

        // Written.
        app.buttons["comment-reply-add"].tap()
        let text = app.textViews["comment-reply-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "no reply editor")
        XCTAssertFalse(app.buttons["comment-reply-save"].isEnabled, "an empty reply can be saved")
        text.tap()
        text.typeText("Thanks, merged")
        snap(app, "writing")
        // Settled first: the keyboard moves the sheet after typing (SettledTap.swift).
        app.buttons["comment-reply-save"].tapWhenSettled(in: app)
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "the reply editor stayed open")
        try await waitFor("the reply was not saved") { try await replies(store, page) == ["Agreed, fixed it", "Thanks, merged"] }
        let mine = app.buttons["comment-reply-1"]
        XCTAssertTrue(mine.waitForExistence(timeout: 5), "the new reply is not listed")
        XCTAssertTrue(mine.label.contains("Thanks, merged"))
        snap(app, "thread")

        // Changed.
        mine.tapWhenSettled(in: app)
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, "Thanks, merged")
        text.tap()
        text.typeText(" today")
        app.buttons["comment-reply-save"].tapWhenSettled(in: app)
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        try await waitFor("the change was not saved") {
            let now = try await replies(store, page)
            return now.count == 2 && now[1].contains("today") && now[1].contains("Thanks")
        }

        // Deleted.
        mine.tapWhenSettled(in: app)
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        app.buttons["comment-reply-delete"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        try await waitFor("the reply was not deleted") { try await replies(store, page) == ["Agreed, fixed it"] }
        XCTAssertTrue(mine.waitForNonExistence(timeout: 5), "the deleted reply is still listed")
        let comment = try await store.objects(on: page).first
        XCTAssertEqual(comment?.commentText, "Check the total", "the comment's words changed")

        app.buttons["comment-cancel"].tap()
        XCTAssertTrue(app.textViews["comment-text"].waitForNonExistence(timeout: 5))
    }

    func testRepliesReadInFrenchAndSpanish() async throws {
        for (language, add, title) in [("fr", "Ajouter une réponse", "Réponse"), ("es", "Añadir respuesta", "Respuesta")] {
            let (app, _, _) = try await openReport(language: language)
            openComment(app)
            let button = app.buttons["comment-reply-add"]
            XCTAssertTrue(button.exists, "\(language): no Add Reply")
            XCTAssertEqual(button.label, add, language)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, "\(language): off the screen")
            snap(app, "editor-\(language)")
            button.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "\(language): no \(title) editor")
            app.buttons["comment-reply-cancel"].tap()
            app.terminate()
        }
    }
}
