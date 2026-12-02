#if os(macOS)
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackUI

/// The browser's bookmarks: one per page, newest first, named after the
/// page, renamed and removed, kept across a relaunch, and where the file
/// lives (never a real one from a test; apart from History's). Device
/// state, like History.
@MainActor @Suite(.serialized) struct BrowserBookmarksTests {
    private func temporaryBookmarks(_ now: @escaping () -> Date = Date.init) -> (BrowserBookmarks, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Bookmarks-\(UUID()).json")
        return (BrowserBookmarks(location: file, now: now), file)
    }

    private func url(_ path: String) -> URL { URL(string: "https://example.com\(path)")! }

    @Test func theStarKeepsAPageOnceAndLetsItGo() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let (bookmarks, file) = temporaryBookmarks { clock }
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(bookmarks.toggle(url("/a"), title: "  Harbour Report \n"))
        clock += 60
        bookmarks.add(url("/b"), title: nil)
        #expect(bookmarks.bookmarks.map(\.title) == ["example.com", "Harbour Report"],
                "not newest first, or not named after the page: \(bookmarks.bookmarks.map(\.title))")
        #expect(bookmarks.bookmarks.first?.added == clock)
        bookmarks.add(url("/a"), title: "Again")
        #expect(bookmarks.bookmarks.count == 2, "a page was kept twice")
        #expect(bookmarks.contains(url("/a")) && !bookmarks.contains(url("/c")) && !bookmarks.contains(nil))
        bookmarks.add(URL(string: "mailto:office@example.com")!, title: "Mail")
        bookmarks.add(URL(string: "about:blank")!, title: nil)
        #expect(bookmarks.bookmarks.count == 2, "something that is not a web page was kept")
        #expect(!bookmarks.toggle(url("/a"), title: "Harbour Report"), "the star did not let the page go")
        #expect(bookmarks.bookmarks.map(\.url.path) == ["/b"])
    }

    @Test func renamedAndRemovedAndKeptAcrossARelaunch() async {
        let (bookmarks, file) = temporaryBookmarks()
        defer { try? FileManager.default.removeItem(at: file) }
        bookmarks.add(url("/a"), title: "A")
        bookmarks.add(url("/b"), title: "B")
        bookmarks.rename(bookmarks.bookmarks[1], to: "  The harbour  ")
        bookmarks.rename(bookmarks.bookmarks[0], to: "   ")
        await bookmarks.settle()
        let again = BrowserBookmarks(location: file)
        #expect(again.bookmarks.map(\.title) == ["B", "The harbour"], "not kept as renamed: \(again.bookmarks.map(\.title))")
        again.remove(again.bookmarks[0])
        await again.settle()
        #expect(BrowserBookmarks(location: file).bookmarks.map(\.url.path) == ["/a"])
    }

    @Test func itNeverTouchesARealFileAndIsApartFromHistory() async {
        let support = URL(fileURLWithPath: "/Users/someone/Library/Application Support")
        let underTests = BrowserBookmarks.location(underTests: true, libraryPath: "/tmp/pn/Library", support: support)
        #expect(underTests.path.hasPrefix(FileManager.default.temporaryDirectory.path), "a test would write \(underTests.path)")
        #expect(BrowserBookmarks.location(underTests: false, libraryPath: "/tmp/pn-dev/Library", support: support).path
                == "/tmp/pn-dev/BrowserBookmarks.json")
        #expect(BrowserBookmarks.location(underTests: false, libraryPath: nil, support: support).path
                == "/Users/someone/Library/Application Support/\(Brand.storageDirectoryName)/BrowserBookmarks.json")
        #expect(BrowserBookmarks.shared.location.path.hasPrefix(FileManager.default.temporaryDirectory.path),
                "this test run's bookmarks are \(BrowserBookmarks.shared.location.path)")
        #expect(BrowserBookmarks.shared.location != BrowserHistory.shared.location, "bookmarks and History share a file")

        // Clear History leaves the bookmarks, beside it, alone.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Beside-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = folder.appendingPathComponent("Library").path
        let history = BrowserHistory(location: BrowserHistory.location(underTests: false, libraryPath: library, support: support))
        let bookmarks = BrowserBookmarks(location: BrowserBookmarks.location(underTests: false, libraryPath: library, support: support))
        history.record(url("/a"), title: "A")
        bookmarks.add(url("/a"), title: "A")
        await history.settle()
        await bookmarks.settle()
        history.clear()
        await history.settle()
        #expect(!FileManager.default.fileExists(atPath: history.location.path))
        #expect(BrowserBookmarks(location: bookmarks.location).bookmarks.map(\.title) == ["A"], "Clear History took the bookmarks")
    }
}
#endif
