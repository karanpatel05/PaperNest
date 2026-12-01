#if os(macOS)
import AppKit
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// Import → Web Page… on the Mac, with real WebKit against pages served on
/// the loopback (`LocalWebServer`): a page laid out on paper with every
/// line on one page and its own, its print styles, its late picture, a
/// picture taller than a page, a download added to a real library, and a
/// page saved and a file opened once the sheet has gone. The sheet's own
/// clicks are not driven here.
@MainActor @Suite(.serialized) struct WebPageMacTests {
    private static func html(_ title: String, _ body: String) -> LocalWebServer.Page {
        LocalWebServer.Page(type: "text/html; charset=utf-8", body: Data("""
        <!doctype html><html><head><meta charset="utf-8"><title>\(title)</title>
        <style>body { font: 16px -apple-system; margin: 0 8px; } p { margin: 6px 0; line-height: 1.4; }
        @media print { .screen-only { display: none; } }</style></head><body>\(body)</body></html>
        """.utf8))
    }

    private static func picture(width: Int, height: Int) -> Data {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return Data() }
        return bitmap.representation(using: .png, properties: [:]) ?? Data()
    }

    private static var pages: [String: LocalWebServer.Page] {
        let numbered = (1...80).map { "<p>Line \($0). The lighthouse keeper wrote down the weather every morning.</p>" }
        let around = (1...6).map { "<p>Line \($0). Before and after the tall picture.</p>" }
        return [
            "/article": html("Harbour Report", """
                <p class="screen-only">SCREEN ONLY</p>
                \(numbered.joined(separator: "\n"))
                <p><img src="/photo.png" loading="lazy" width="300" height="200" alt=""></p>
                """),
            "/tall": html("Tall Picture", """
                \(around.prefix(3).joined())
                <p><img src="/tall.png" width="300" height="1600" alt=""></p>
                \(around.suffix(3).joined())
                """),
            "/photo.png": LocalWebServer.Page(type: "image/png", body: picture(width: 300, height: 200)),
            "/tall.png": LocalWebServer.Page(type: "image/png", body: picture(width: 300, height: 1600)),
            "/report.zip": LocalWebServer.Page(type: "application/zip", body: Data(repeating: 7, count: 2048)),
        ]
    }

    /// A web page model whose page sits in an offscreen window at the
    /// printed width, as the sheet shows it.
    @MainActor private final class Opened {
        let page = WebPageModel()
        let window: NSWindow
        init() {
            window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: WebPageModel.columnWidth, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
            page.webView.frame = window.contentLayoutRect
            window.contentView = page.webView
        }
    }

    private func serve() async throws -> (LocalWebServer, String) {
        let server = try LocalWebServer(pages: Self.pages)
        let port = try await server.start()
        return (server, "http://localhost:\(port)")
    }

    private func open(_ address: String) async throws -> Opened {
        let opened = Opened()
        opened.page.address = address
        opened.page.go()
        let loaded = await waitFor(timeout: .seconds(20)) { opened.page.hasPage && !opened.page.isLoading }
        try #require(loaded, "the page did not open: \(String(describing: opened.page.failure))")
        return opened
    }

    /// The line numbers on each page of `document`.
    private func lineNumbers(_ document: PDFDocument) throws -> [[Int]] {
        let pattern = try Regex("Line ([0-9]+)\\.")
        return (0..<document.pageCount).map { index in
            let text = document.page(at: index)?.string ?? ""
            return text.matches(of: pattern).compactMap { Int($0.output[1].substring ?? "") }
        }
    }

    @Test func aPageIsLaidOutOnPaperWithEveryLineOnOnePage() async throws {
        let (server, base) = try await serve()
        defer { server.stop() }
        let opened = try await open("\(base)/article")
        let data = try #require(await opened.page.printedPages(), "nothing was printed")
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount >= 3, "\(document.pageCount) pages")
        for index in 0..<document.pageCount {
            #expect(document.page(at: index)?.bounds(for: .mediaBox).size == WebPageModel.paper, "page \(index + 1)")
        }

        let perPage = try lineNumbers(document)
        let all = perPage.flatMap { $0 }
        #expect(all.sorted() == Array(1...80), "lines missing or on two pages: \(all.sorted())")
        #expect(Set(all).count == all.count, "a line was cut across two pages")
        for (page, numbers) in perPage.enumerated() where !numbers.isEmpty {
            #expect(numbers == Array(numbers.min()!...numbers.max()!), "page \(page + 1) skips lines: \(numbers)")
        }
        for (earlier, later) in zip(perPage, perPage.dropFirst()) where !earlier.isEmpty && !later.isEmpty {
            #expect(earlier.max()! < later.min()!, "pages out of order")
        }
        // Each page carries only its own words: not the whole page each time.
        let whole = try await opened.page.webView.pdf()
        #expect(data.count < whole.count * 3, "\(data.count) bytes against \(whole.count) for the page in one piece")

        #expect(!(document.string ?? "").contains("SCREEN ONLY"), "the screen's styles were printed, not the print ones")
        #expect(opened.page.webView.mediaType == nil, "the page was left in its print styles")
        #expect(server.requests.contains("/photo.png"), "the late picture was never asked for")
    }

    @Test func aPictureTallerThanAPageIsCutButTheTextAroundItIsNot() async throws {
        let (server, base) = try await serve()
        defer { server.stop() }
        let opened = try await open("\(base)/tall")
        let data = try #require(await opened.page.printedPages())
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount >= 2, "\(document.pageCount) pages")
        let all = try lineNumbers(document).flatMap { $0 }
        #expect(all.sorted() == [1, 2, 3, 4, 5, 6], "\(all.sorted())")
    }

    private func library() async throws -> (URL, LibraryModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("WebPageMac-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        return (root, LibraryModel(session: session))
    }

    /// A file the page offers is asked about, then added to the library;
    /// the page on show can still be saved.
    @Test func aDownloadIsAskedAboutAndAddedToTheLibrary() async throws {
        let (server, base) = try await serve()
        defer { server.stop() }
        let (root, library) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let opened = try await open("\(base)/article")
        opened.page.library = library
        opened.page.webView.load(URLRequest(url: try #require(URL(string: "\(base)/report.zip"))))
        #expect(await waitFor(timeout: .seconds(10)) { opened.page.question != nil }, "the file was not asked about")
        #expect(opened.page.question?.name == "report.zip")
        opened.page.answer(true)
        let row = try #require(opened.page.downloads.first)
        #expect(await waitFor(timeout: .seconds(20)) { if case .saved = row.state { true } else { false } },
                "not saved: \(row.state)")
        let store = try #require(library.session.environment?.store)
        let kept = try await store.items(in: .all)
        #expect(kept.map(\.item.name) == ["report"])
        #expect(kept.first?.file?.byteCount == 2048)
        #expect(!FileManager.default.fileExists(atPath: row.directory.path), "the temporary copy was left behind")
        #expect(opened.page.hasPage, "the page on show can no longer be saved")
    }

    /// Saving asks where, in the browser's own window, keeps the page there
    /// and says where it went; nothing is opened, and the browser stays.
    /// Open on a saved download, in the browser shown over a library, waits
    /// for it to close.
    @Test func aSavedPageGoesWhereChosenAndOpenWaitsForTheBrowserToClose() async throws {
        let (server, base) = try await serve()
        defer { server.stop() }
        let (root, library) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let opened = try await open("\(base)/article")
        let pdf = try #require(await opened.page.printedPages())
        let saving = Task { await library.saveWebPage(pdf, name: opened.page.documentName) }
        #expect(await waitFor(timeout: .seconds(10)) { library.importLocationRequest != nil }, "no place was asked for")
        library.importLocationChoice = .home
        library.finishImportLocation()
        let kept = await saving.value
        #expect(kept?.name == "Harbour Report" && kept?.folderName == nil, "not said where it went: \(String(describing: kept))")
        let store = try #require(library.session.environment?.store)
        let saved = try #require(try await store.items(in: .all).first { $0.item.name == "Harbour Report" })
        #expect(saved.item.kind == .document && saved.pageCount >= 3)
        #expect(saved.id == kept?.id)
        #expect(library.importedFilePreview == nil, "saving opened something")

        // Into a new folder: said by the folder's name.
        let again = Task { await library.saveWebPage(pdf, name: "Second copy") }
        #expect(await waitFor(timeout: .seconds(10)) { library.importLocationRequest != nil })
        library.importLocationChoice = .newFolder("Clippings")
        library.finishImportLocation()
        #expect(await again.value?.folderName == "Clippings")

        // A saved download opened from the tray: shown once the browser is gone.
        opened.page.library = library
        opened.page.webView.load(URLRequest(url: try #require(URL(string: "\(base)/report.zip"))))
        #expect(await waitFor(timeout: .seconds(10)) { opened.page.question != nil })
        opened.page.answer(true)
        let row = try #require(opened.page.downloads.first)
        #expect(await waitFor(timeout: .seconds(20)) { if case .saved = row.state { true } else { false } })
        guard case .saved(let id) = row.state else { return }
        library.pendingOpen = id
        await library.finishWebPage()
        #expect(library.importedFilePreview?.summary.id == id, "Open did not show the file")
        #expect(library.pendingOpen == nil)
    }
}
#endif
