#if os(macOS)
import AppKit
import Foundation
import Testing
import WebKit
import PaperTackCore
import PaperTackTestSupport
@testable import PaperTackUI

/// The browser's History: what is recorded and how, what survives a
/// relaunch, Clear, and where the file lives (never a real one from a test
/// or a run on a throwaway library). Device state, not library data.
@MainActor @Suite(.serialized) struct BrowserHistoryTests {
    private func temporaryHistory(_ now: @escaping () -> Date = Date.init) -> (BrowserHistory, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("History-\(UUID()).json")
        return (BrowserHistory(location: file, now: now), file)
    }

    private func url(_ path: String) -> URL { URL(string: "https://example.com\(path)")! }

    @Test func pagesAreListedNewestFirstAndARepeatAtTheTopIsUpdated() async {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let (history, file) = temporaryHistory { clock }
        defer { try? FileManager.default.removeItem(at: file) }
        history.record(url("/a"), title: "A")
        clock += 60
        history.record(url("/b"), title: "B")
        clock += 60
        history.record(url("/b"), title: "B, again")
        #expect(history.visits.map(\.title) == ["B, again", "A"], "a repeat of the top page was added again")
        #expect(history.visits.first?.date == clock)
        history.record(url("/a"), title: "A")
        #expect(history.visits.map(\.url.path) == ["/a", "/b", "/a"], "a page visited again after another is listed again")
        history.record(URL(string: "mailto:someone@example.com")!, title: "Mail")
        history.record(URL(string: "about:blank")!, title: nil)
        #expect(history.visits.count == 3, "something that is not a web page was recorded")
        // A title that came after the page loaded.
        history.record(url("/c"), title: nil)
        history.retitle(url("/c"), title: "C")
        #expect(history.visits.first?.title == "C")
        // Arriving late, after another page: the newest visit of its own takes it.
        history.retitle(url("/a"), title: "A, renamed")
        #expect(history.visits.map(\.title) == ["C", "A, renamed", "B, again", "A"], "\(history.visits.map(\.title))")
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

    @Test func atMostTheLimitIsKept() {
        let (history, file) = temporaryHistory()
        defer { try? FileManager.default.removeItem(at: file) }
        for index in 0..<(BrowserHistory.limit + 5) { history.record(url("/\(index)"), title: "\(index)") }
        #expect(history.visits.count == BrowserHistory.limit)
        #expect(history.visits.first?.title == "\(BrowserHistory.limit + 4)" && history.visits.last?.title == "5")
    }

    @Test func itSurvivesARelaunchAndClearRemovesTheFile() async {
        let (history, file) = temporaryHistory()
        defer { try? FileManager.default.removeItem(at: file) }
        history.record(url("/a"), title: "A")
        history.record(url("/b"), title: "B")
        await history.settle()
        let again = BrowserHistory(location: file)
        #expect(again.visits.map(\.title) == ["B", "A"], "History did not survive a relaunch")
        again.remove(again.visits[1])
        await again.settle()
        #expect(BrowserHistory(location: file).visits.map(\.title) == ["B"])
        again.clear()
        await again.settle()
        #expect(again.visits.isEmpty && !FileManager.default.fileExists(atPath: file.path), "Clear left the file")
        #expect(BrowserHistory(location: file).visits.isEmpty)
    }

    @Test func itNeverTouchesARealHistoryFromATestOrAThrowawayLibrary() {
        let support = URL(fileURLWithPath: "/Users/someone/Library/Application Support")
        let underTests = BrowserHistory.location(underTests: true, libraryPath: "/tmp/pn/Library", support: support)
        #expect(underTests.path.hasPrefix(FileManager.default.temporaryDirectory.path), "a test would write \(underTests.path)")
        let throwaway = BrowserHistory.location(underTests: false, libraryPath: "/tmp/pn-dev/Library", support: support)
        #expect(throwaway.path == "/tmp/pn-dev/BrowserHistory.json")
        let real = BrowserHistory.location(underTests: false, libraryPath: nil, support: support)
        // Beside the library, whose folder keeps the former name.
        #expect(real.path == "/Users/someone/Library/Application Support/PaperNest/BrowserHistory.json")
        #expect(BrowserHistory.shared.location.path.hasPrefix(FileManager.default.temporaryDirectory.path),
                "this test run's History is \(BrowserHistory.shared.location.path)")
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
        let (history, file) = temporaryHistory()
        defer { try? FileManager.default.removeItem(at: file) }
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
        let (history, file) = temporaryHistory()
        defer { try? FileManager.default.removeItem(at: file) }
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
