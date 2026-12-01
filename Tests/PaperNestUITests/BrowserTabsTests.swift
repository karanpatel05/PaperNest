#if os(macOS)
import AppKit
import Foundation
import Testing
import WebKit
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// The browser window's tabs: one to begin with, new ones after the one on
/// show and sharing one private website data store, closing showing the
/// neighbour (and the last leaving an empty tab), a link that asks for a new
/// window opening a tab, and a file still arriving kept when its tab closes.
/// Real pages from a server on this Mac, in WebKit.
@MainActor @Suite(.serialized) struct BrowserTabsTests {
    private static func html(_ title: String, _ body: String) -> LocalWebServer.Page {
        LocalWebServer.Page(type: "text/html; charset=utf-8", body: Data(
            "<!doctype html><html><head><meta charset=\"utf-8\"><title>\(title)</title></head><body>\(body)</body></html>".utf8))
    }

    private static let pages: [String: LocalWebServer.Page] = [
        "/first": html("First Page", "<h1>First</h1><a id=\"new\" href=\"/third\" target=\"_blank\">Open the third page</a>"),
        "/second": html("Second Page", "<h1>Second</h1>"),
        "/third": html("Third Page", "<h1>Third</h1>"),
        // A megabyte over about six seconds.
        "/big.bin": LocalWebServer.Page(type: "application/octet-stream", body: Data(repeating: 1, count: 1_000_000),
                                        pieces: 24, pause: 0.25),
    ]

    private func serve() async throws -> (LocalWebServer, String) {
        let server = try LocalWebServer(pages: Self.pages)
        let port = try await server.start()
        return (server, "http://localhost:\(port)")
    }

    /// Puts `page`'s web view in a window that is never shown, and opens `address`.
    private func show(_ page: WebPageModel, _ address: String) async -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        page.webView.frame = window.contentLayoutRect
        window.contentView = page.webView
        page.address = address
        page.go()
        // Loaded, and its title read (it can come a moment after the load).
        _ = await waitFor(timeout: .seconds(15)) { page.hasPage && !page.isLoading && page.title?.isEmpty == false }
        return window
    }

    @Test func aWindowStartsWithOneTabAndNewTabsShareOnePrivateStore() {
        let tabs = BrowserTabs()
        #expect(tabs.tabs.count == 1 && tabs.selected === tabs.tabs[0])
        let first = tabs.selected
        let second = tabs.newTab()
        #expect(tabs.tabs.map(\.id) == [first.id, second.id] && tabs.selected === second)
        tabs.select(first)
        let between = tabs.newTab()
        #expect(tabs.tabs.map(\.id) == [first.id, between.id, second.id], "a new tab goes after the one on show")
        let stores = tabs.tabs.map { ObjectIdentifier($0.webView.configuration.websiteDataStore) }
        #expect(Set(stores).count == 1, "each tab has a store of its own: a sign-in would not carry over")
        #expect(!tabs.dataStore.isPersistent, "the tabs' store keeps things after the window closes")
        tabs.closeAll()
    }

    @Test func closingATabShowsItsNeighbourAndTheLastLeavesAnEmptyOne() {
        let tabs = BrowserTabs()
        let a = tabs.selected, b = tabs.newTab(), c = tabs.newTab()
        tabs.select(b)
        tabs.close(b)
        #expect(tabs.tabs.map(\.id) == [a.id, c.id] && tabs.selected === c, "the next tab is not shown")
        tabs.close(c)
        #expect(tabs.selected === a)
        tabs.close(a)
        #expect(tabs.tabs.count == 1 && tabs.selected !== a && tabs.selected.url == nil, "closing the last tab left none")
        #expect(tabs.retired.isEmpty)
        tabs.closeAll()
    }

    @Test func aLinkThatAsksForANewWindowOpensATab() async throws {
        let (server, base) = try await serve()
        defer { server.stop() }
        let tabs = BrowserTabs()
        let first = tabs.selected
        let window = await show(first, "\(base)/first")
        defer { window.contentView = nil; tabs.closeAll() }
        #expect(first.title == "First Page")
        _ = try? await first.webView.evaluateJavaScript("document.getElementById('new').click()")
        #expect(await waitFor(timeout: .seconds(10)) { tabs.tabs.count == 2 }, "no tab was opened for the link")
        let opened = tabs.selected
        #expect(opened !== first, "the new tab is not the one shown")
        #expect(await waitFor(timeout: .seconds(15)) { opened.url?.path == "/third" }, "the new tab did not open the page: \(String(describing: opened.url))")
        #expect(first.url?.path == "/first", "the first tab left its page")
        #expect(ObjectIdentifier(opened.webView.configuration.websiteDataStore) == ObjectIdentifier(tabs.dataStore))
    }

    @Test func aTabClosedWhileAFileArrivesKeepsTheDownload() async throws {
        let (server, base) = try await serve()
        defer { server.stop() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BrowserTabs-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root.appendingPathComponent("Library"))
        await session.bootstrap()
        let tabs = BrowserTabs()
        tabs.library = LibraryModel(session: session)
        let first = tabs.selected
        let window = await show(first, "\(base)/second")
        defer { window.contentView = nil }
        first.webView.load(URLRequest(url: try #require(URL(string: "\(base)/big.bin"))))
        #expect(await waitFor(timeout: .seconds(10)) { first.question != nil }, "the file was not asked about")
        first.answer(true)
        let row = try #require(first.downloads.first)
        #expect(await waitFor(timeout: .seconds(5)) { row.received > 0 })
        tabs.newTab()
        tabs.close(first)
        #expect(!tabs.tabs.contains { $0 === first } && tabs.retired.contains { $0 === first }, "the closed tab's download was dropped")
        #expect(tabs.pages.flatMap(\.downloads).contains { $0 === row }, "the download is no longer listed")
        #expect(await waitFor(timeout: .seconds(30)) { if case .saved = row.state { true } else { false } },
                "the download stopped with its tab: \(row.state)")
        let kept = try await session.environment!.store.items(in: .all)
        #expect(kept.map(\.item.name) == ["big"])
        tabs.closeAll()
    }
}
#endif
