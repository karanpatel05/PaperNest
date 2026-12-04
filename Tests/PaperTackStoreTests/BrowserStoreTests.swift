import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// The browser's bookmarks and History in the library (schema v29): one
/// bookmark per page, newest first, renamed and removed; visits folded when
/// the top page loads again, retitled, trimmed to the limit and cleared;
/// web pages only; kept across reopening; queued for iCloud; and a library
/// from v28 opening with the tables and nothing else changed.
@Suite struct BrowserStoreTests {
    private func url(_ path: String) -> URL { URL(string: "https://example.com\(path)")! }

    @Test func bookmarksAreKeptOncePerPageNewestFirstAndRenamedAndRemoved() async throws {
        let dir = TempDirectory()
        do {
            let store = try LibraryStore(directory: dir.url)
            let first = try #require(try await store.addWebBookmark(url("/a"), title: "  Harbour Report \n"))
            #expect(first.title == "Harbour Report")
            let second = try #require(try await store.addWebBookmark(url("/b"), title: nil))
            #expect(second.title == "example.com", "a page with no title is not named after its host")
            #expect(try await store.addWebBookmark(url("/a"), title: "Again") == nil, "a page was kept twice")
            #expect(try await store.addWebBookmark(URL(string: "mailto:office@example.com")!, title: "Mail") == nil)
            #expect(try await store.addWebBookmark(URL(string: "about:blank")!, title: nil) == nil)
            #expect(try await store.webBookmarks().map(\.title) == ["example.com", "Harbour Report"])

            #expect(try await store.renameWebBookmark(first.id, to: "  The harbour  "))
            #expect(try await store.renameWebBookmark(first.id, to: "   ") == false, "an empty name changed something")
            #expect(try await store.renameWebBookmark(first.id, to: "The harbour") == false, "the same name counted as a change")
        }
        // Reopened: kept as left.
        let store = try LibraryStore(directory: dir.url)
        let kept = try await store.webBookmarks()
        #expect(kept.map(\.title) == ["example.com", "The harbour"])
        #expect(kept[1].modifiedAt > kept[1].createdAt, "a rename did not move the bookmark's time")
        try await store.removeWebBookmarks(at: url("/b"))
        try await store.removeWebBookmark(kept[1].id)
        #expect(try await store.webBookmarks().isEmpty)
    }

    @Test func visitsAreFoldedRetitledTrimmedAndCleared() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.recordWebVisit(url("/a"), title: "A")
        try await store.recordWebVisit(url("/b"), title: "B")
        try await store.recordWebVisit(url("/b"), title: "B, again")
        try await store.recordWebVisit(url("/b"), title: "")
        #expect(try await store.webVisits().map(\.title) == ["B, again", "A"], "the top page was listed twice")
        try await store.recordWebVisit(url("/a"), title: "A")
        #expect(try await store.webVisits().map(\.url.path) == ["/a", "/b", "/a"], "a page visited again after another is not listed again")
        try await store.recordWebVisit(URL(string: "mailto:office@example.com")!, title: "Mail")
        #expect(try await store.webVisits().count == 3, "something that is not a web page was recorded")

        // A late title: the newest visit of that page takes it.
        try await store.recordWebVisit(url("/c"), title: nil)
        try await store.retitleWebVisit(url("/c"), title: "C")
        try await store.retitleWebVisit(url("/a"), title: "A, renamed")
        #expect(try await store.webVisits().map(\.title) == ["C", "A, renamed", "B, again", "A"])

        let one = try #require(try await store.webVisits().last)
        try await store.removeWebVisit(one.id)
        #expect(try await store.webVisits().count == 3)
        try await store.clearWebVisits()
        #expect(try await store.webVisits().isEmpty)
    }

    @Test func atMostTheLimitIsKeptTheNewest() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        for index in 0..<(BrowserStore.visitLimit + 5) { try await store.recordWebVisit(url("/\(index)"), title: "\(index)") }
        let visits = try await store.webVisits()
        #expect(visits.count == BrowserStore.visitLimit)
        #expect(visits.first?.title == "\(BrowserStore.visitLimit + 4)" && visits.last?.title == "5")
        #expect(try await store.testWebVisitRows() == BrowserStore.visitLimit, "older visits were hidden, not removed")
    }

    @Test func bookmarksAndVisitsAreQueuedForICloudOnlyWhileSyncing() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let early = try #require(try await store.addWebBookmark(url("/early"), title: "Early"))
        try await store.recordWebVisit(url("/early"), title: "Early")
        #expect(try await store.testQueuedForSync().isEmpty, "queued while sync is off")
        try await store.syncSetEnabled(true)
        let queued = try await store.testQueuedForSync()
        #expect(queued.contains { $0.hasPrefix("webBookmark \(early.id) save ") }, "turning sync on did not queue a bookmark: \(queued)")
        #expect(queued.contains { $0.hasPrefix("webVisit ") }, "turning sync on did not queue a visit: \(queued)")

        // Made and let go before it was ever sent: nothing to tell iCloud.
        let later = try #require(try await store.addWebBookmark(url("/later"), title: "Later"))
        #expect(try await store.testQueuedForSync().contains { $0.hasPrefix("webBookmark \(later.id) save ") })
        try await store.removeWebBookmark(later.id)
        let after = try await store.testQueuedForSync()
        #expect(!after.contains { $0.contains(later.id) }, "\(after)")
    }

    /// Bookmarks files as Safari, Chrome and Firefox export them, and as a
    /// backup writes them: every link with its name and time, folders
    /// flattened, entities read, the odd timestamp in milliseconds.
    @Test func bookmarksFilesFromOtherBrowsersAreRead() throws {
        let safari = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <HTML><META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
            <Title>Bookmarks</Title><H1>Bookmarks</H1>
            <DT><H3 FOLDED>Favourites</H3>
            <DL><p>
            <DT><A HREF="https://www.apple.com/">Apple</A>
            <DT><A HREF="https://example.com/a?x=1&amp;y=2">Tom &amp; Jerry&#39;s &#x263A;</A>
            </DL><p>
            """
        let read = BrowserBackup.bookmarks(fromHTML: Data(safari.utf8))
        #expect(read.map(\.url.absoluteString) == ["https://www.apple.com/", "https://example.com/a?x=1&y=2"])
        #expect(read.map(\.title) == ["Apple", "Tom & Jerry's ☺"], "\(read.map(\.title))")
        #expect(read.allSatisfy { $0.createdAt == nil })

        let chrome = """
            <DT><A HREF="https://es.wikipedia.org/wiki/Faro_de_H%C3%A9rcules" ADD_DATE="1700000000" ICON="data:image/png;base64,AAAA">Torre de Hércules</A>
            <DT><A HREF="javascript:alert(1)" ADD_DATE="1700000001">Bookmarklet</A>
            <dt><a href='https://lower.example/' add_date="1700000002000">lower <b>case</b>, milliseconds</a>
            """
        let links = BrowserBackup.bookmarks(fromHTML: Data(chrome.utf8))
        #expect(links.count == 3)
        #expect(links.first?.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(links.last?.createdAt == Date(timeIntervalSince1970: 1_700_000_002), "milliseconds not read as such")
        #expect(links.last?.title == "lower case, milliseconds", "a tag inside a name was kept")
        #expect(BrowserBackup.bookmarks(fromHTML: Data("<html><body>No links here.</body></html>".utf8)).isEmpty)

        // A backup's own file reads back as it was written.
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let kept = [WebBookmark(id: "1", url: URL(string: "https://example.com/b")!, title: "B & <b>", createdAt: date, modifiedAt: date)]
        let back = BrowserBackup.bookmarks(fromHTML: BrowserBackup.bookmarksHTML(kept, title: "Bookmarks"))
        #expect(back.map(\.url) == kept.map(\.url) && back.map(\.title) == ["B & <b>"] && back.first?.createdAt == date)
    }

    @Test func importingSkipsPagesAlreadyKeptAndCountsTheRest() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        _ = try await store.addWebBookmark(url("/kept"), title: "Kept")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let added = try await store.importWebBookmarks([
            (url: url("/kept"), title: "Kept again", createdAt: date),
            (url: url("/new"), title: "New", createdAt: date),
            (url: url("/new"), title: "New twice", createdAt: date),
            (url: URL(string: "javascript:alert(1)")!, title: "Bookmarklet", createdAt: date),
        ])
        #expect(added == 1)
        #expect(try await store.webBookmarks().map(\.title).sorted() == ["Kept", "New"])
    }

    /// What a backup holds of them, readable without the app: the bookmarks
    /// as a file browsers import, escaped; History as CSV, quoted.
    @Test func backupFilesAreReadableWithoutTheApp() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let bookmark = WebBookmark(id: "b", url: URL(string: "https://example.com/a?x=1&y=2")!, title: "Tom & \"Jerry\" <3",
                                   createdAt: date, modifiedAt: date)
        let html = String(decoding: BrowserBackup.bookmarksHTML([bookmark], title: "Bookmarks"), as: UTF8.self)
        #expect(html.hasPrefix("<!DOCTYPE NETSCAPE-Bookmark-file-1>\n"))
        #expect(html.contains("<TITLE>Bookmarks</TITLE>"))
        #expect(html.contains("<DT><A HREF=\"https://example.com/a?x=1&amp;y=2\" ADD_DATE=\"1700000000\">Tom &amp; &quot;Jerry&quot; &lt;3</A>"),
                "\(html)")
        let visit = WebVisit(id: "v", url: URL(string: "https://example.com/b")!, title: "Report, \"final\"", visitedAt: date)
        let csv = String(decoding: BrowserBackup.historyCSV([visit], timeZone: TimeZone(identifier: "UTC")!), as: UTF8.self)
        #expect(csv == "Date,Title,Address\r\n2023-11-14T22:13:20Z,\"Report, \"\"final\"\"\",https://example.com/b\r\n", "\(csv)")
    }

    /// A library from v28 opens at the latest version with both tables, and
    /// otherwise as it was: its triggers plus the new tables', its indexes.
    @Test func aLibraryFromV28OpensWithTheTablesAndNothingElseChanged() async throws {
        let dir = TempDirectory()
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 28 { try raw.execute(migration.sql) }
        try raw.setUserVersion(28)
        let triggers = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        let indexes = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
        raw.close()
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(try await store.testAllTriggerNames().subtracting(LaterTriggers.after(28))
                == triggers.subtracting(LaterTriggers.droppedAfter(28)))
        #expect(try await store.testAllTriggerNames().isSuperset(of: LaterTriggers.after(28)
            .subtracting(LaterTriggers.droppedAfter(28))))
        #expect(try await store.testAllIndexNames() == indexes)
        try await store.recordWebVisit(url("/a"), title: "A")
        _ = try await store.addWebBookmark(url("/a"), title: "A")
        #expect(try await store.webVisits().count == 1)
        #expect(try await store.webBookmarks().count == 1)
    }
}

extension LibraryStore {
    func testWebVisitRows() throws -> Int {
        try db.query("SELECT count(*) FROM web_visits") { $0.int(0) }.first ?? 0
    }
}
