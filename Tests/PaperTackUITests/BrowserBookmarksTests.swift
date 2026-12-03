#if os(macOS)
import Foundation
import Testing
import PaperTackCore
import PaperTackStore
@testable import PaperTackUI

/// The browser's bookmarks, kept in the library (schema v29) and synced: the
/// star keeps a page once and lets it go; renamed and removed; another
/// device's bookmark shown once it arrives; a bookmarks file from before
/// they synced taken in once and removed.
@MainActor @Suite(.serialized) struct BrowserBookmarksTests {
    private func url(_ path: String) -> URL { URL(string: "https://example.com\(path)")! }

    private func library(legacyFile: URL? = nil) async throws -> (BrowserBookmarks, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserBookmarks-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let session = LibrarySession(libraryURL: root.appendingPathComponent("Library"))
        await session.bootstrap()
        let bookmarks = BrowserBookmarks()
        await bookmarks.attach(session, legacyFile: legacyFile ?? root.appendingPathComponent("none.json"))
        return (bookmarks, root)
    }

    @Test func theStarKeepsAPageOnceAndLetsItGo() async throws {
        let (bookmarks, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        bookmarks.toggle(url("/a"), title: "  Harbour Report \n")
        await bookmarks.settle()
        #expect(bookmarks.contains(url("/a")) && !bookmarks.contains(url("/b")) && !bookmarks.contains(nil))
        #expect(bookmarks.bookmarks.map(\.title) == ["Harbour Report"])
        bookmarks.toggle(url("/b"), title: nil)
        await bookmarks.settle()
        #expect(bookmarks.bookmarks.map(\.title) == ["example.com", "Harbour Report"], "not newest first, or not named after the host")
        bookmarks.toggle(url("/a"), title: "Harbour Report")
        await bookmarks.settle()
        #expect(bookmarks.bookmarks.map(\.url.path) == ["/b"], "the star did not let the page go")
        let store = try #require(bookmarks.session?.environment?.store)
        #expect(try await store.webBookmarks() == bookmarks.bookmarks, "the list is not what the library holds")
    }

    @Test func renamedAndRemoved() async throws {
        let (bookmarks, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        bookmarks.toggle(url("/a"), title: "A")
        await bookmarks.settle()
        bookmarks.rename(bookmarks.bookmarks[0], to: "  The harbour  ")
        await bookmarks.settle()
        bookmarks.rename(bookmarks.bookmarks[0], to: "   ")
        await bookmarks.settle()
        #expect(bookmarks.bookmarks.map(\.title) == ["The harbour"])
        bookmarks.remove(bookmarks.bookmarks[0])
        await bookmarks.settle()
        #expect(bookmarks.bookmarks.isEmpty)
    }

    @Test func anotherDevicesBookmarkIsShownOnceItArrives() async throws {
        let (bookmarks, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try #require(bookmarks.session?.environment?.store)
        _ = try await store.addWebBookmark(url("/elsewhere"), title: "From the iPad")
        #expect(!bookmarks.contains(url("/elsewhere")))
        await bookmarks.reload()
        #expect(bookmarks.contains(url("/elsewhere")))
    }

    /// A bookmarks file from another browser: its pages kept, counted; the
    /// same file again adds nothing; a file with no links is not bookmarks.
    @Test func aFileFromAnotherBrowserIsImported() async throws {
        let (bookmarks, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Exported.html")
        try Data("""
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <DL><p>
            <DT><A HREF="https://example.com/one" ADD_DATE="1700000000">One</A>
            <DT><A HREF="https://example.com/two" ADD_DATE="1700000060">Two</A>
            </DL><p>
            """.utf8).write(to: file)
        #expect(await bookmarks.importFile(at: file) == .added(2))
        #expect(bookmarks.bookmarks.map(\.title) == ["Two", "One"], "not by their times: \(bookmarks.bookmarks.map(\.title))")
        #expect(await bookmarks.importFile(at: file) == .nothingNew)
        let notes = root.appendingPathComponent("Notes.html")
        try Data("<html><body>Just words.</body></html>".utf8).write(to: notes)
        #expect(await bookmarks.importFile(at: notes) == .unreadable)
        #expect(await bookmarks.importFile(at: root.appendingPathComponent("missing.html")) == .unreadable)
    }

    @Test func aBookmarksFileFromBeforeSyncIsTakenInOnceAndRemoved() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserBookmarks-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("BrowserBookmarks.json")
        let older = Date(timeIntervalSinceReferenceDate: 800_000_000), newer = older.addingTimeInterval(60)
        let saved = """
            [{"id":"\(UUID().uuidString)","url":"https://example.com/b","title":"B","added":\(newer.timeIntervalSinceReferenceDate)},
             {"id":"\(UUID().uuidString)","url":"https://example.com/a","title":"A","added":\(older.timeIntervalSinceReferenceDate)},
             {"id":"\(UUID().uuidString)","url":"https://example.com/a","title":"A twice","added":\(older.timeIntervalSinceReferenceDate)}]
            """
        try Data(saved.utf8).write(to: file)
        let session = LibrarySession(libraryURL: root.appendingPathComponent("Library"))
        await session.bootstrap()
        let bookmarks = BrowserBookmarks()
        await bookmarks.attach(session, legacyFile: file)
        #expect(bookmarks.bookmarks.map(\.title) == ["B", "A"], "\(bookmarks.bookmarks.map(\.title))")
        #expect(bookmarks.bookmarks.map(\.createdAt) == [newer, older], "not kept with their times")
        #expect(!FileManager.default.fileExists(atPath: file.path), "the file was left")
    }
}
#endif
