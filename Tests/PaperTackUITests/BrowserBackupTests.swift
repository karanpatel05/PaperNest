import Foundation
import Testing
import PaperTackCore
import PaperTackStore
@testable import PaperTackUI

/// Backups hold the web browser's bookmarks and History (owner, 2026-12-02:
/// "Yes, backups"): the bookmarks as a file any browser imports, History as
/// CSV, each only when there is something in it.
@MainActor @Suite struct BrowserBackupTests {
    @Test func theBookmarksAndHistoryAreInTheBackupOnlyWhenThereAreAny() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackBrowserBackup-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        func files() async throws -> [(String, String)] {
            try await LibraryBackupEntries.entries(in: env).compactMap { entry in
                if case .data(_, let filename, let data) = entry { return (filename, String(decoding: data, as: UTF8.self)) }
                return nil
            }
        }
        #expect(try await files().isEmpty, "a file for an empty browser")

        _ = try await env.store.addWebBookmark(URL(string: "https://example.com/report")!, title: "Harbour Report")
        try await env.store.recordWebVisit(URL(string: "https://example.com/second")!, title: "Second Page")
        let made = try await files()
        #expect(made.map(\.0) == ["\(L10n.webBookmarksTitle).html", "\(L10n.webHistoryTitle).csv"], "\(made.map(\.0))")
        let bookmarks = try #require(made.first?.1)
        #expect(bookmarks.hasPrefix("<!DOCTYPE NETSCAPE-Bookmark-file-1>"))
        #expect(bookmarks.contains("HREF=\"https://example.com/report\"") && bookmarks.contains(">Harbour Report</A>"))
        let history = try #require(made.last?.1)
        #expect(history.hasPrefix("Date,Title,Address\r\n") && history.contains(",Second Page,https://example.com/second\r\n"))
    }
}
