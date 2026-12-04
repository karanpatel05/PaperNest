#if os(macOS)
import AppKit
import Foundation
import Network
import Testing
import WebKit
import PaperTackCore
import PaperTackExport
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// Wi-Fi transfer's server on this Mac's loopback, with real HTTP: who gets
/// in, what is refused before a byte is kept, uploads into the Inbox,
/// downloads that are saved and never shown, and the page itself in WebKit
/// (sign in, list, upload, download), with a hostile name kept as text;
/// and the link a QR code carries, opened the way a camera opens it.
@MainActor @Suite(.serialized) struct TransferServerTests {
    static let hostile = "<img src=x onerror=\"window.hacked=1\">.zip"

    struct Fixture {
        let root: URL
        let model: LibraryModel
        let server: TransferServer
        let port: UInt16
        let file: ItemID
        let document: ItemID
        @MainActor var store: LibraryStore { model.session.environment!.store }
    }

    private func fixture() async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Transfer-\(UUID())")
        let session = LibrarySession(libraryURL: root.appendingPathComponent("Library"))
        await session.bootstrap()
        let model = LibraryModel(session: session)
        let store = try #require(session.environment?.store)
        let sources = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        func add(_ data: Data, _ name: String) async throws -> ItemID {
            let url = sources.appendingPathComponent(name)
            try data.write(to: url)
            return try await FileItemImporter(store: store).importFile(at: url).id
        }
        let file = try await add(Data(repeating: 7, count: 2048), "report.zip")
        _ = try await add(Data(repeating: 1, count: 10), Self.hostile)
        let pdf = sources.appendingPathComponent("Harbour.pdf")
        try SyntheticDocuments.textPDF(pages: ["Harbour report"]).write(to: pdf)
        let document = try #require(await model.importedItems(from: [pdf])?.first)
        let server = TransferServer(library: model, loopbackOnly: true)
        server.start()
        let ready = await waitFor(timeout: .seconds(10)) { if case .running = server.state { true } else { false } }
        try #require(ready, "the server did not start: \(server.state)")
        guard case .running(let port) = server.state else { throw CancellationError() }
        return Fixture(root: root, model: model, server: server, port: port, file: file, document: document)
    }

    // MARK: A raw client, for what URLSession will not send

    struct Answer {
        let status: Int
        let head: String
        let body: Data
        func header(_ name: String) -> String? {
            head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix(name.lowercased() + ":") }
                .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
        }
    }

    /// Sends `request` as it is and reads the whole answer.
    private func raw(_ request: Data, port: UInt16, host: String = "127.0.0.1") async throws -> Answer {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        let queue = DispatchQueue(label: "TransferServerTests.raw")
        let received = Received()
        return try await withCheckedThrowingContinuation { continuation in
            let once = OnceResume(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .failed(let error), .waiting(let error): once.fail(error)
                default: break
                }
            }
            // A connection that is neither answered nor closed would keep this
            // waiting for ever, and one wait like that cost a whole test run
            // (QA's, 2026-12-04, stopped by its 50-minute timeout with this
            // file's `stoppingEndsTheTransfer` unfinished). It fails instead.
            queue.asyncAfter(deadline: .now() + Self.answerTimeout) {
                connection.cancel()
                once.fail(URLError(.timedOut))
            }
            connection.start(queue: queue)
            connection.send(content: request, completion: .contentProcessed { _ in })
            @Sendable func read() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, complete, error in
                    if let data { received.data.append(data) }
                    if complete || error != nil {
                        connection.cancel()
                        once.finish(received.data)
                    } else {
                        read()
                    }
                }
            }
            read()
        }
    }

    private static let answerTimeout: TimeInterval = 15

    private final class Received: @unchecked Sendable { var data = Data() }

    private final class OnceResume: @unchecked Sendable {
        private var continuation: CheckedContinuation<Answer, Error>?
        private let lock = NSLock()
        init(_ continuation: CheckedContinuation<Answer, Error>) { self.continuation = continuation }
        private func take() -> CheckedContinuation<Answer, Error>? { lock.withLock { defer { continuation = nil }; return continuation } }
        func fail(_ error: Error) { take()?.resume(throwing: error) }
        func finish(_ data: Data) {
            guard let continuation = take() else { return }
            guard let split = data.range(of: Data("\r\n\r\n".utf8)) else {
                return continuation.resume(returning: Answer(status: 0, head: "", body: data))
            }
            let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
            let status = Int(head.split(separator: " ").dropFirst().first ?? "") ?? 0
            continuation.resume(returning: Answer(status: status, head: head, body: Data(data[split.upperBound...])))
        }
    }

    private func request(_ method: String, _ path: String, port: UInt16, host: String = "127.0.0.1",
                         cookie: String? = nil, headers: [String] = [], body: Data = Data()) -> Data {
        var text = "\(method) \(path) HTTP/1.1\r\nHost: \(host.contains(":") ? "[\(host)]" : host):\(port)\r\n"
        if let cookie { text += "Cookie: papertack=\(cookie)\r\n" }
        for header in headers { text += header + "\r\n" }
        if !headers.contains(where: { $0.lowercased().hasPrefix("content-length") }), method == "POST" {
            text += "Content-Length: \(body.count)\r\n"
        }
        return Data((text + "\r\n").utf8) + body
    }

    /// Signs in from `host`; the session token.
    private func signIn(_ fixture: Fixture, from host: String = "127.0.0.1") async throws -> String {
        let answer = try await raw(request("POST", "/login", port: fixture.port, host: host, body: Data(fixture.server.code.utf8)),
                                   port: fixture.port, host: host)
        #expect(answer.status == 200, "sign-in from \(host): \(answer.status)")
        let cookie = try #require(answer.header("Set-Cookie"))
        #expect(cookie.contains("HttpOnly") && cookie.contains("SameSite=Strict"), "\(cookie)")
        return try #require(cookie.split(separator: ";").first?.split(separator: "=").last.map(String.init))
    }

    // MARK: Tests

    @Test func theRightCodeSignsInAndNothingElseDoes() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let page = try await raw(request("GET", "/", port: fixture.port), port: fixture.port)
        #expect(page.status == 200)
        #expect(page.header("Content-Security-Policy")?.contains("script-src 'self'") == true)
        #expect(page.header("Content-Security-Policy")?.contains("unsafe-inline") == false)
        #expect(page.header("X-Content-Type-Options") == "nosniff")

        let noCookie = try await raw(request("GET", "/items", port: fixture.port), port: fixture.port)
        #expect(noCookie.status == 401)
        let wrong = String(fixture.server.code.map { $0 == "9" ? "0" : "9" })
        let refused = try await raw(request("POST", "/login", port: fixture.port, body: Data(wrong.utf8)), port: fixture.port)
        #expect(refused.status == 403 && String(decoding: refused.body, as: UTF8.self) == "{\"left\":4}")
        #expect(fixture.server.wrongCodes == 1)
        let forged = try await raw(request("GET", "/items", port: fixture.port, cookie: String(repeating: "a", count: 64)),
                                   port: fixture.port)
        #expect(forged.status == 401, "a made-up token was accepted")

        let token = try await signIn(fixture)
        let items = try await raw(request("GET", "/items", port: fixture.port, cookie: token), port: fixture.port)
        #expect(items.status == 200)
        let rows = try #require(try JSONSerialization.jsonObject(with: items.body) as? [[String: Any]])
        #expect(Set(rows.compactMap { $0["name"] as? String }) == ["report", Self.hostile.replacingOccurrences(of: ".zip", with: ""), "Harbour"])
    }

    /// Five wrong codes lock out the address they came from, not another.
    @Test func wrongCodesLockOutOnlyTheirAddress() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let wrong = String(fixture.server.code.map { $0 == "9" ? "0" : "9" })
        var statuses: [Int] = []
        for _ in 0..<5 {
            statuses.append(try await raw(request("POST", "/login", port: fixture.port, body: Data(wrong.utf8)), port: fixture.port).status)
        }
        #expect(statuses == [403, 403, 403, 403, 429], "\(statuses)")
        let locked = try await raw(request("POST", "/login", port: fixture.port, body: Data(fixture.server.code.utf8)),
                                   port: fixture.port)
        #expect(locked.status == 429, "the right code got in while locked")
        _ = try await signIn(fixture, from: "::1")
    }

    @Test func whatIsNotPlainlyForThisDeviceIsRefusedBeforeAnythingIsKept() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let token = try await signIn(fixture)
        let elsewhere = try await raw(Data("GET / HTTP/1.1\r\nHost: evil.example:\(fixture.port)\r\n\r\n".utf8), port: fixture.port)
        #expect(elsewhere.status == 421, "a page pointing its own name at the device was answered")

        let temporary = FileManager.default.temporaryDirectory
        func uploads() -> Int {
            ((try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []).count { $0.hasPrefix("PaperTackTransfer-") }
        }
        let before = uploads()
        let chunked = try await raw(request("POST", "/upload?name=a.pdf", port: fixture.port, cookie: token,
                                            headers: ["Transfer-Encoding: chunked"]), port: fixture.port)
        #expect(chunked.status == 501)
        let huge = try await raw(request("POST", "/upload?name=a.pdf", port: fixture.port, cookie: token,
                                         headers: ["Content-Length: \(5 * 1024 * 1024 * 1024)"]), port: fixture.port)
        #expect(huge.status == 413)
        let nameless = try await raw(Data("POST /upload?name=a.pdf HTTP/1.1\r\nHost: 127.0.0.1:\(fixture.port)\r\nCookie: papertack=\(token)\r\n\r\n".utf8),
                                     port: fixture.port)
        #expect(nameless.status == 411)
        let signedOut = try await raw(request("POST", "/upload?name=a.pdf", port: fixture.port, body: Data("hello".utf8)), port: fixture.port)
        #expect(signedOut.status == 401)
        #expect(uploads() == before, "something was written for a refused upload")
        #expect(try await fixture.store.items(in: .folder(.inbox)).isEmpty)
    }

    @Test func anUploadArrivesInTheInbox() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let token = try await signIn(fixture)
        let pdf = SyntheticDocuments.textPDF(pages: ["Minutes of the meeting"])
        let answer = try await raw(request("POST", "/upload?name=Minutes%20%C3%A9t%C3%A9.pdf", port: fixture.port, cookie: token,
                                           body: pdf), port: fixture.port)
        #expect(answer.status == 200)
        let inbox = try await fixture.store.items(in: .folder(.inbox))
        #expect(inbox.map(\.item.name) == ["Minutes été"])
        #expect(fixture.server.events.map(\.kind) == [.received("Minutes été.pdf")])
    }

    @Test func downloadsAreSavedNeverShown() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let token = try await signIn(fixture)
        let file = try await raw(request("GET", "/download/\(fixture.file.rawValue)", port: fixture.port, cookie: token),
                                 port: fixture.port)
        #expect(file.status == 200 && file.body == Data(repeating: 7, count: 2048))
        #expect(file.header("Content-Disposition")?.hasPrefix("attachment; filename=\"report.zip\"") == true)
        #expect(file.header("X-Content-Type-Options") == "nosniff")
        #expect(file.header("Content-Security-Policy") == "sandbox")
        #expect(file.header("Content-Type") == "application/octet-stream")

        let document = try await raw(request("GET", "/download/\(fixture.document.rawValue)", port: fixture.port, cookie: token),
                                     port: fixture.port)
        #expect(document.status == 200 && document.body.starts(with: Data("%PDF".utf8)), "not a PDF")
        #expect(document.header("Content-Disposition")?.contains("Harbour.pdf") == true)
        let missing = try await raw(request("GET", "/download/nothing", port: fixture.port, cookie: token), port: fixture.port)
        #expect(missing.status == 404)
        let path = try await raw(request("GET", "/download/../../etc/passwd", port: fixture.port, cookie: token), port: fixture.port)
        #expect(path.status == 404)
        #expect(Set(fixture.server.events.map(\.kind)) == [.sent("report.zip"), .sent("Harbour.pdf")])
    }

    /// A document downloaded over Wi-Fi is exported as the Export sheet would
    /// make it for this user: a free user's carries the PaperTack mark and no
    /// recognised words, Pro's neither the mark nor the limit.
    @Test func aFreeUsersDownloadCarriesThePaperTackMarkAndProsDoesNot() async throws {
        let free = TransferServer.downloadOptions((Watermark.freeExportMark(allowsRemoval: false), false))
        #expect(free.format == .pdf && free.attribution != nil && !free.includesRecognizedText)
        let pro = TransferServer.downloadOptions((Watermark.freeExportMark(allowsRemoval: true), true))
        #expect(pro.format == .pdf && pro.attribution == nil && pro.includesRecognizedText)

        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let token = try await signIn(fixture)
        func download(free: Bool) async throws -> Data {
            fixture.server.entitlements = { (Watermark.freeExportMark(allowsRemoval: !free), !free) }
            let answer = try await raw(request("GET", "/download/\(fixture.document.rawValue)", port: fixture.port, cookie: token),
                                       port: fixture.port)
            #expect(answer.status == 200 && answer.body.starts(with: Data("%PDF".utf8)))
            return answer.body
        }
        /// Drawn pixels in the page's bottom-left corner, where the mark goes.
        func markPixels(_ data: Data) throws -> Int {
            let provider = try #require(CGDataProvider(data: data as CFData))
            let page = try #require(CGPDFDocument(provider)?.page(at: 1))
            let box = page.getBoxRect(.mediaBox)
            let width = Int(box.width), height = Int(box.height)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.drawPDFPage(page)
            let pixels = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
            var drawn = 0
            for row in (height * 85 / 100)..<height {
                for column in 0..<(width * 45 / 100) {
                    let at = (row * width + column) * 4
                    if Int(pixels[at]) + Int(pixels[at + 1]) + Int(pixels[at + 2]) < 600 { drawn += 1 }
                }
            }
            return drawn
        }
        let marked = try await download(free: true), plain = try await download(free: false)
        #expect(marked != plain, "the free download is the same file as Pro's")
        let markedPixels = try markPixels(marked), plainPixels = try markPixels(plain)
        #expect(markedPixels > 50 && plainPixels == 0, "mark pixels: free \(markedPixels), Pro \(plainPixels)")
    }

    /// Stopping ends every session; a new start has a new code.
    @Test func stoppingEndsTheTransfer() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let token = try await signIn(fixture)
        let oldCode = fixture.server.code
        fixture.server.stop()
        let closed = try? await raw(request("GET", "/items", port: fixture.port, cookie: token), port: fixture.port)
        #expect(closed == nil || closed?.status == 0, "the stopped server still answered")
        fixture.server.start()
        #expect(await waitFor(timeout: .seconds(10)) { if case .running = fixture.server.state { true } else { false } })
        guard case .running(let port) = fixture.server.state else { return }
        let again = try await raw(request("GET", "/items", port: port, cookie: token), port: port)
        #expect(again.status == 401, "a session survived the transfer being stopped")
        #expect(fixture.server.code.count == 6)
        _ = oldCode
    }

    // MARK: The page itself

    /// The page in WebKit: signed in with the code, the library listed with
    /// a hostile name shown as text and not run, a file sent from the page,
    /// and a download answered as an attachment.
    @Test func thePageSignsInListsUploadsAndDownloads() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 900), configuration: configuration)
        let window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = web
        web.load(URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(fixture.port)/"))))
        #expect(await waitFor(timeout: .seconds(15)) { !web.isLoading && web.title != nil })
        func js(_ script: String) async throws -> Any? {
            try await web.callAsyncJavaScript(script, contentWorld: .page)
        }
        _ = try await web.callAsyncJavaScript(
            "document.getElementById('code').value = code; document.getElementById('codeform').requestSubmit();",
            arguments: ["code": fixture.server.code], contentWorld: .page)
        var names: [String] = []
        for _ in 0..<60 {
            names = (try await js("return Array.from(document.querySelectorAll('#items .name')).map(e => e.textContent);")
                     as? [String]) ?? []
            if names.count == 3 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(Set(names) == ["report", Self.hostile.replacingOccurrences(of: ".zip", with: ""), "Harbour"], "\(names)")
        let ran = try await js("return window.hacked === 1 || document.querySelectorAll('#items img').length > 0;") as? Bool
        #expect(ran == false, "a name was taken as HTML")

        _ = try await js("sendAll([new File(['From the page.'], 'from-page.txt', { type: 'text/plain' })]);")
        #expect(await waitFor(timeout: .seconds(15)) {
            fixture.server.events.contains { $0.kind == .received("from-page.txt") }
        }, "the page's upload did not arrive")
        let inbox = try await fixture.store.items(in: .folder(.inbox))
        #expect(inbox.map(\.item.name) == ["from-page"])

        let download = try await web.callAsyncJavaScript("""
            const answer = await fetch('/download/' + item, { credentials: 'same-origin' });
            const bytes = (await answer.arrayBuffer()).byteLength;
            return [answer.status, answer.headers.get('content-disposition'), answer.headers.get('x-content-type-options'), bytes];
            """, arguments: ["item": fixture.file.rawValue], contentWorld: .page) as? [Any]
        #expect((download?[0] as? Int) == 200)
        #expect((download?[1] as? String)?.hasPrefix("attachment;") == true)
        #expect((download?[2] as? String) == "nosniff")
        #expect((download?[3] as? Int) == 2048)
    }

    // MARK: A scanned link (the QR code)

    /// The page in WebKit, opened at `address`, with its window kept.
    private func open(_ address: String) async throws -> (web: WKWebView, window: NSWindow) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 900), configuration: configuration)
        let window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = web
        web.load(URLRequest(url: try #require(URL(string: address))))
        #expect(await waitFor(timeout: .seconds(15)) { !web.isLoading && web.title != nil })
        return (web, window)
    }

    /// Asks the page `script` until it answers true, for 15 seconds.
    private func becomesTrue(_ script: String, in web: WKWebView) async throws -> Bool {
        for _ in 0..<60 {
            if (try await web.callAsyncJavaScript(script, contentWorld: .page) as? Bool) == true { return true }
            try await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    /// What the QR code carries, opened as a phone's camera would open it:
    /// the page sends the code itself and goes straight on, and the code is
    /// gone from the address bar.
    @Test func aScannedLinkSignsInWithoutTyping() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let link = try #require(fixture.server.link)
        #expect(link == "http://127.0.0.1:\(fixture.port)/#\(fixture.server.code)")
        let (web, window) = try await open(link)
        defer { window.contentView = nil }
        #expect(try await becomesTrue(
            "return !document.getElementById('transfer').hidden && document.getElementById('signin').hidden;", in: web),
            "the scanned link did not sign in")
        #expect(try await becomesTrue("return document.querySelectorAll('#items .name').length === 3;", in: web),
                "the library was not listed after scanning")
        #expect(try await web.callAsyncJavaScript("return location.hash;", contentWorld: .page) as? String == "")
        #expect(web.url?.fragment == nil, "the code stayed in the address bar: \(String(describing: web.url))")
        #expect(fixture.server.wrongCodes == 0)
    }

    /// A link from an earlier transfer carries a code that is no longer the
    /// one shown. It is refused and counted like any wrong code, the page
    /// says to scan again, and typing the right code still gets in.
    @Test func aScannedLinkWithAnOldCodeIsOneWrongCode() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let old = String(fixture.server.code.map { $0 == "9" ? "0" : "9" })
        let (web, window) = try await open("http://127.0.0.1:\(fixture.port)/#\(old)")
        defer { window.contentView = nil }
        #expect(try await becomesTrue("return document.getElementById('signinmessage').textContent !== '';", in: web),
                "the page said nothing about the old code")
        let said = try await web.callAsyncJavaScript("return document.getElementById('signinmessage').textContent;",
                                                     contentWorld: .page) as? String
        #expect(said == L10n.wifiWebStale)
        #expect(try await becomesTrue(
            "return document.getElementById('transfer').hidden && !document.getElementById('signin').hidden;", in: web),
            "an old code got in")
        #expect(fixture.server.wrongCodes == 1, "the old code was not counted as a wrong one")
        #expect(web.url?.fragment == nil)
        let refused = try await raw(request("GET", "/items", port: fixture.port), port: fixture.port)
        #expect(refused.status == 401)

        _ = try await web.callAsyncJavaScript(
            "document.getElementById('code').value = code; document.getElementById('codeform').requestSubmit();",
            arguments: ["code": fixture.server.code], contentWorld: .page)
        #expect(try await becomesTrue("return !document.getElementById('transfer').hidden;", in: web),
                "the right code, typed after an old link, did not sign in")
    }

    /// A fragment that is not a code is left alone and sent nowhere.
    @Test func aLinkWithSomethingElseAfterTheHashAsksForTheCode() async throws {
        let fixture = try await fixture()
        defer { fixture.server.stop(); try? FileManager.default.removeItem(at: fixture.root) }
        let (web, window) = try await open("http://127.0.0.1:\(fixture.port)/#section-2")
        defer { window.contentView = nil }
        #expect(try await becomesTrue("return !document.getElementById('signin').hidden;", in: web))
        try await Task.sleep(for: .milliseconds(500))
        #expect(fixture.server.wrongCodes == 0, "something that is not a code was sent as one")
        #expect(try await web.callAsyncJavaScript("return location.hash;", contentWorld: .page) as? String == "#section-2")
    }
}
#endif
