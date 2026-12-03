#if os(macOS)
import AppKit
import Foundation
import Testing
import WebKit
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// The browser's History, kept in the library (schema v29) and synced: pages
/// recorded, folded, retitled, removed and cleared through it; another
/// device's visits shown once they arrive; a History file from before it
/// synced taken in once and removed; tabs recording their pages in WebKit;
/// and addresses shown with their accents.
@MainActor @Suite(.serialized) struct BrowserHistoryTests {
    private func url(_ path: String) -> URL { URL(string: "https://example.com\(path)")! }

    /// History over a library of its own, with no file from before.
    private func library() async throws -> (BrowserHistory, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserHistory-\(UUID())")
        let session = LibrarySession(libraryURL: root.appendingPathComponent("Library"))
        await session.bootstrap()
        let history = BrowserHistory()
        await history.attach(session, legacyFile: root.appendingPathComponent("none.json"))
        return (history, root)
    }

    @Test func pagesAreKeptInTheLibraryFoldedRetitledRemovedAndCleared() async throws {
        let (history, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        history.record(url("/a"), title: "A")
        history.record(url("/b"), title: "B")
        history.record(url("/b"), title: "B, again")
        history.record(url("/c"), title: nil)
        history.retitle(url("/c"), title: "C")
        await history.settle()
        #expect(history.visits.map(\.title) == ["C", "B, again", "A"], "\(history.visits.map(\.title))")
        let store = try #require(history.session?.environment?.store)
        #expect(try await store.webVisits() == history.visits, "the list is not what the library holds")
        history.remove(history.visits[1])
        await history.settle()
        #expect(history.visits.map(\.title) == ["C", "A"])
        history.clear()
        await history.settle()
        #expect(history.visits.isEmpty)
        #expect(try await store.webVisits().isEmpty)
    }

    /// A visit another device made, written to the library as sync writes
    /// it: shown once History reloads.
    @Test func anotherDevicesVisitIsShownOnceItArrives() async throws {
        let (history, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try #require(history.session?.environment?.store)
        try await store.recordWebVisit(url("/elsewhere"), title: "From the iPad")
        #expect(history.visits.isEmpty)
        await history.reload()
        #expect(history.visits.map(\.title) == ["From the iPad"])
    }

    /// The file a build from before sync kept: taken in once, with its
    /// times, then removed; not again.
    @Test func aHistoryFileFromBeforeSyncIsTakenInOnceAndRemoved() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserHistory-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("BrowserHistory.json")
        let older = Date(timeIntervalSinceReferenceDate: 800_000_000), newer = older.addingTimeInterval(3600)
        let saved = """
            [{"id":"\(UUID().uuidString)","url":"https://example.com/b","title":"B","date":\(newer.timeIntervalSinceReferenceDate)},
             {"id":"\(UUID().uuidString)","url":"https://example.com/a","title":"A","date":\(older.timeIntervalSinceReferenceDate)}]
            """
        try Data(saved.utf8).write(to: file)
        let session = LibrarySession(libraryURL: root.appendingPathComponent("Library"))
        await session.bootstrap()
        let history = BrowserHistory()
        await history.attach(session, legacyFile: file)
        #expect(history.visits.map(\.title) == ["B", "A"], "\(history.visits.map(\.title))")
        #expect(history.visits.map(\.visitedAt) == [newer, older], "not kept with their times")
        #expect(!FileManager.default.fileExists(atPath: file.path), "the file was left")
        let again = BrowserHistory()
        await again.attach(session, legacyFile: file)
        #expect(again.visits.count == 2, "taken in twice")
    }

    /// Never a real file from a test.
    @Test func underTestsTheOldFileIsLookedForInATemporaryFolder() {
        #expect(BrowserLegacyFiles.historyLocation().path.hasPrefix(FileManager.default.temporaryDirectory.path))
        #expect(BrowserLegacyFiles.bookmarksLocation().path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }

    /// Accents are shown, not escapes; what could disguise an address is not.
    @Test func addressesShowTheirAccentsButNothingThatCouldDisguiseThem() throws {
        let accented = try #require(URL(string: "https://es.wikipedia.org/wiki/Faro_de_H%C3%A9rcules"))
        #expect(BrowserHistory.shownAddress(accented) == "https://es.wikipedia.org/wiki/Faro_de_Hércules")
        let spaced = try #require(URL(string: "https://example.com/rapport%20annuel"))
        #expect(BrowserHistory.shownAddress(spaced) == "https://example.com/rapport annuel")
        let plain = try #require(URL(string: "https://example.com/a?b=c"))
        #expect(BrowserHistory.shownAddress(plain) == "https://example.com/a?b=c")
        // A right-to-left override, a zero-width space, a line break, a
        // no-break space: left escaped.
        for escaped in ["https://example.com/%E2%80%AEfdp.exe", "https://example.com/a%E2%80%8Bb",
                        "https://example.com/a%0Ab", "https://example.com/a%C2%A0b"] {
            let url = try #require(URL(string: escaped))
            #expect(BrowserHistory.shownAddress(url) == escaped, "\(escaped) was decoded")
        }
    }

    private static func html(_ body: String, pieces: Int = 1, pause: TimeInterval = 0) -> LocalWebServer.Page {
        LocalWebServer.Page(type: "text/html; charset=utf-8", body: Data(body.utf8), pieces: pieces, pause: pause)
    }

    /// A window's tabs recording into `history`, the one on show in an
    /// offscreen window.
    @MainActor private final class Window {
        let tabs = BrowserTabs()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        var page: WebPageModel { tabs.selected }
        init(_ history: BrowserHistory) {
            tabs.history = history
            tabs.selected.webView.frame = window.contentLayoutRect
            window.contentView = tabs.selected.webView
        }
        func close() { window.contentView = nil; tabs.closeAll() }
    }

    /// Tabs record what they load, in WebKit, and not a load that failed.
    @Test func tabsRecordTheirPagesAndNotFailures() async throws {
        let server = try LocalWebServer(pages: [
            "/one": Self.html("<title>Page One</title><h1>One</h1>"),
            "/two": Self.html("<title>Page Two</title><h1>Two</h1>"),
        ])
        let port = try await server.start()
        defer { server.stop() }
        let (history, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let opened = Window(history)
        defer { opened.close() }
        let tabs = opened.tabs
        let page = opened.page
        for path in ["/one", "/two"] {
            page.address = "http://localhost:\(port)\(path)"
            page.go()
            #expect(await waitFor(timeout: .seconds(15)) { history.visits.first?.url.path == path })
        }
        #expect(await waitFor(timeout: .seconds(5)) { history.visits.map(\.title) == ["Page Two", "Page One"] },
                "not recorded with their titles: \(history.visits.map(\.title))")
        // A port nothing listens on.
        let gone = try LocalWebServer(pages: [:])
        let closed = try await gone.start()
        gone.stop()
        page.address = "http://localhost:\(closed)/"
        page.go()
        #expect(await waitFor(timeout: .seconds(15)) { page.failure != nil })
        #expect(history.visits.count == 2, "a failed load was recorded")
        // A second tab records into the same History.
        let second = tabs.newTab()
        #expect(second.history === history)
    }

    /// A page's title can come while it is still arriving, after the page
    /// before was recorded (WebKit's `url` has moved on by then): it is the
    /// new page's, not the old one's.
    @Test func aTitleArrivingWhileAPageLoadsIsNotGivenToThePageBefore() async throws {
        let filler = String(repeating: "<p>The lighthouse keeper wrote down the weather every morning.</p>\n", count: 200)
        let server = try LocalWebServer(pages: [
            "/one": Self.html("<title>Page One</title><h1>One</h1>"),
            "/slow": Self.html("<title>Slow Page</title><h1>Slow</h1>\(filler)", pieces: 5, pause: 0.6),
        ])
        let port = try await server.start()
        defer { server.stop() }
        let (history, root) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let opened = Window(history)
        defer { opened.close() }
        let page = opened.page
        page.address = "http://localhost:\(port)/one"
        page.go()
        #expect(await waitFor(timeout: .seconds(15)) { history.visits.map(\.title) == ["Page One"] })

        page.address = "http://localhost:\(port)/slow"
        page.go()
        let midway = await waitFor(timeout: .seconds(10)) { page.title == "Slow Page" && page.isLoading }
        try #require(midway, "the slow page's title did not come while it loaded (title \(String(describing: page.title)))")
        #expect(history.visits.map(\.title) == ["Page One"], "the title went to the page before: \(history.visits.map(\.title))")
        #expect(await waitFor(timeout: .seconds(15)) { history.visits.first?.url.path == "/slow" }, "the slow page was not recorded")
        #expect(history.visits.map(\.title) == ["Slow Page", "Page One"], "\(history.visits.map(\.title))")
    }
}
#endif
