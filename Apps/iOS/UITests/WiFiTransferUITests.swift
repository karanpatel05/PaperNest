import CoreImage
import Network
import XCTest
import PaperTackCore
import PaperTackStore

/// Wi-Fi transfer end to end on the Simulator: the screen's address and
/// code read from it, then HTTP from this runner, through a raw TCP client
/// as a browser would send, without App Transport Security in the way.
///
/// **The traffic goes to 127.0.0.1.** The address shown is the Mac's own on
/// its network (the Simulator shares it), but with the Mac's firewall on,
/// a connection to it from here completes its handshake and never reaches
/// the app (measured 2026-11-26: the app logged no connection at all).
/// `testTheNetworkAddressAnswers` tries it and says so when that happens.
/// Run on a simulator no other session is testing on. Screenshots:
/// `/tmp/pn-wifi-shots`.
@MainActor final class WiFiTransferUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func seed() async throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/papertack-wifi-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        let source = base.appendingPathComponent("report.zip")
        try Data(repeating: 7, count: 4096).write(to: source)
        let staged = try store.assets.store(contentsOf: source, kind: .file, originalFilename: "report.zip")
        _ = try await store.createFileItem(named: "report", asset: staged, uti: "public.zip-archive", originalFilename: "report.zip")
        return library
    }

    private func launch(_ library: URL, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : "\(language)_\(language.uppercased())"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-wifi-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func any(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The library's Import → Wi-Fi Transfer….
    private func openTransfer(in app: XCUIApplication, label: String = "Wi-Fi Transfer…", allDocuments: String = "All Documents",
                              file: StaticString = #filePath, line: UInt = #line) {
        let row = app.cells.containing(.any, identifier: "sidebar-documents").firstMatch
        let files = app.buttons["home-files"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !row.exists, !files.exists { usleep(250_000) }
        if row.exists, row.isHittable {
            row.tap()
        } else {
            files.tap()
            let listed = app.staticTexts[allDocuments].firstMatch
            XCTAssertTrue(listed.waitForExistence(timeout: 10), "no All Documents under Files", file: file, line: line)
            listed.tap()
        }
        let importButton = app.buttons["library-import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 10), "no Import in the library", file: file, line: line)
        importButton.tap()
        let choice = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "import-wifi", label)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "Import does not offer \(label)", file: file, line: line)
        choice.tap()
    }

    /// The address and code the screen shows.
    private func shown(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws -> (host: String, port: UInt16, code: String) {
        let address = any("wifi-address", in: app)
        XCTAssertTrue(address.waitForExistence(timeout: 20),
                      "no address shown; no network: \(any("wifi-no-network", in: app).exists)", file: file, line: line)
        let text = try XCTUnwrap(address.value as? String, file: file, line: line)
        let url = try XCTUnwrap(URL(string: text), file: file, line: line)
        let code = try XCTUnwrap(any("wifi-code", in: app).value as? String, file: file, line: line)
        return (try XCTUnwrap(url.host, file: file, line: line), UInt16(try XCTUnwrap(url.port, file: file, line: line)), code)
    }

    // MARK: A raw HTTP client

    struct Answer {
        let status: Int
        let head: String
        let body: Data
        func header(_ name: String) -> String? {
            head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix(name.lowercased() + ":") }
                .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
        }
    }

    private final class Box: @unchecked Sendable {
        var data = Data()
        var done = false
        let lock = NSLock()
    }

    /// Sends a request and reads the whole answer; status 0 when nothing answered.
    private func send(_ method: String, _ path: String, host: String, port: UInt16, cookie: String? = nil,
                      body: Data = Data()) async -> Answer {
        var text = "\(method) \(path) HTTP/1.1\r\nHost: \(host):\(port)\r\n"
        if let cookie { text += "Cookie: papertack=\(cookie)\r\n" }
        if method == "POST" { text += "Content-Length: \(body.count)\r\n" }
        let request = Data((text + "\r\n").utf8) + body
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        let box = Box()
        connection.stateUpdateHandler = { state in
            if case .failed = state { box.lock.withLock { box.done = true } }
            if case .waiting = state { box.lock.withLock { box.done = true }; connection.cancel() }
        }
        connection.start(queue: DispatchQueue(label: "WiFiTransferUITests.client"))
        connection.send(content: request, completion: .contentProcessed { _ in })
        @Sendable func read() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, complete, error in
                box.lock.withLock { if let data { box.data.append(data) } }
                if complete || error != nil {
                    box.lock.withLock { box.done = true }
                    connection.cancel()
                } else {
                    read()
                }
            }
        }
        read()
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !box.lock.withLock({ box.done }) { try? await Task.sleep(for: .milliseconds(50)) }
        connection.cancel()
        let data = box.lock.withLock { box.data }
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return Answer(status: 0, head: "", body: Data()) }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
        return Answer(status: Int(head.split(separator: " ").dropFirst().first ?? "") ?? 0, head: head,
                      body: Data(data[split.upperBound...]))
    }

    private func signIn(_ code: String, host: String, port: UInt16, file: StaticString = #filePath, line: UInt = #line) async throws -> String {
        let answer = await send("POST", "/login", host: host, port: port, body: Data(code.utf8))
        XCTAssertEqual(answer.status, 200, "sign-in at \(host)", file: file, line: line)
        let cookie = try XCTUnwrap(answer.header("Set-Cookie"), file: file, line: line)
        return try XCTUnwrap(cookie.split(separator: ";").first?.split(separator: "=").last.map(String.init), file: file, line: line)
    }

    // MARK: Tests

    func testAComputerOnTheNetworkSendsAndTakesFiles() async throws {
        continueAfterFailure = false
        let library = try await seed()
        let app = launch(library)
        defer { app.terminate() }
        openTransfer(in: app)
        let (shownHost, port, code) = try shown(in: app)
        XCTAssertFalse(shownHost.hasPrefix("127."), "the address shown is the loopback, which a computer cannot reach")
        XCTAssertTrue(LocalNetwork.isLocal(shownHost), "\(shownHost) is not a local-network address")
        // The notice is the list's last row, built only once scrolled to on an
        // iPad's sheet: looked for there, then the list goes back to the top,
        // where the warnings and the activity lead.
        let list = app.collectionViews.containing(.any, identifier: "wifi-address").firstMatch
        let area = list.exists ? list.frame : app.frame
        func drag(_ dy: CGFloat) {
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: area.midX, dy: area.midY - dy / 2))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)))
        }
        let notice = any("wifi-notice", in: app)
        for _ in 0..<6 where !notice.exists { drag(-area.height * 0.4) }
        XCTAssertTrue(notice.exists, "nothing says transfers are not encrypted")
        let address = any("wifi-address", in: app)
        for _ in 0..<6 where !(address.exists && address.isHittable) { drag(area.height * 0.4) }
        snap(app, "screen")

        // Through the loopback (see the note at the top).
        let host = "127.0.0.1"
        let page = await send("GET", "/", host: host, port: port)
        XCTAssertEqual(page.status, 200)
        XCTAssertTrue(String(decoding: page.body, as: UTF8.self).contains("/app.js"))

        // A wrong code is said on the device.
        let wrong = String(code.map { $0 == "9" ? "0" : "9" })
        let refused = await send("POST", "/login", host: host, port: port, body: Data(wrong.utf8))
        XCTAssertEqual(refused.status, 403)
        let warning = any("wifi-wrong", in: app)
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "the wrong code was not said on the device")
        XCTAssertTrue(warning.label.contains("1"), warning.label)

        let token = try await signIn(code, host: host, port: port)
        let pdf = SyntheticDocuments.textPDF(pages: ["From the computer"])
        let upload = await send("POST", "/upload?name=From%20computer.pdf", host: host, port: port, cookie: token, body: pdf)
        XCTAssertEqual(upload.status, 200)
        let store = try LibraryStore(directory: library)
        let inbox = try await store.items(in: .folder(.inbox))
        XCTAssertEqual(inbox.map(\.item.name), ["From computer"])

        let items = await send("GET", "/items", host: host, port: port, cookie: token)
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: items.body) as? [[String: Any]])
        let reportID = try XCTUnwrap(rows.first { $0["name"] as? String == "report" }?["id"] as? String)
        let download = await send("GET", "/download/\(reportID)", host: host, port: port, cookie: token)
        XCTAssertEqual(download.status, 200)
        XCTAssertEqual(download.body, Data(repeating: 7, count: 4096))
        XCTAssertEqual(download.header("X-Content-Type-Options"), "nosniff")

        let latest = any("wifi-event-0", in: app)
        XCTAssertTrue(latest.waitForExistence(timeout: 10))
        XCTAssertTrue(latest.label.contains("report.zip"), "the download is not in the activity: \(latest.label)")
        XCTAssertTrue(any("wifi-event-1", in: app).label.contains("From computer.pdf"))
        snap(app, "activity")

        // Done ends it.
        app.buttons["wifi-done"].tap()
        XCTAssertTrue(app.buttons["library-import"].waitForExistence(timeout: 10))
        let closed = await send("GET", "/", host: host, port: port)
        XCTAssertEqual(closed.status, 0, "the transfer still answered after Done")
    }

    /// Leaving the app stops the transfer; coming back starts a new one.
    func testLeavingTheAppStopsTheTransfer() async throws {
        continueAfterFailure = false
        let library = try await seed()
        let app = launch(library)
        defer { app.terminate() }
        openTransfer(in: app)
        let (_, port, code) = try shown(in: app)
        let host = "127.0.0.1"
        let token = try await signIn(code, host: host, port: port)
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        let away = await send("GET", "/items", host: host, port: port, cookie: token)
        XCTAssertEqual(away.status, 0, "the transfer answered while the app was away")
        app.activate()
        let (_, newPort, _) = try shown(in: app)
        let again = await send("GET", "/items", host: host, port: newPort, cookie: token)
        XCTAssertEqual(again.status, 401, "a session survived leaving the app")
    }

    /// The address shown, from the network side. Skipped, saying why, when
    /// nothing answers there: the Mac's firewall holds connections from the
    /// network for the Simulator's apps.
    func testTheNetworkAddressAnswers() async throws {
        continueAfterFailure = false
        let library = try await seed()
        let app = launch(library)
        defer { app.terminate() }
        openTransfer(in: app)
        let (host, port, code) = try shown(in: app)
        let page = await send("GET", "/", host: host, port: port)
        if page.status == 0 {
            throw XCTSkip("nothing answered at \(host):\(port); the Mac's firewall holds connections from the network "
                          + "for the Simulator's apps. A device check.")
        }
        XCTAssertEqual(page.status, 200)
        _ = try await signIn(code, host: host, port: port)
    }

    func testTheWordsInFrenchAndSpanish() async throws {
        continueAfterFailure = false
        let library = try await seed()
        for (language, choice, all, title) in [("fr", "Transfert Wi-Fi…", "Tous les documents", "Transfert Wi-Fi"),
                                                ("es", "Transferencia por Wi-Fi…", "Todos los documentos", "Transferencia por Wi-Fi")] {
            let app = launch(library, language: language)
            openTransfer(in: app, label: choice, allDocuments: all)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "\(language): no \(title)")
            _ = try shown(in: app)
            snap(app, "screen-\(language)")
            app.terminate()
        }
    }

    // MARK: The QR code

    /// Every QR code a reader finds in `image`.
    static func readQR(_ image: UIImage) -> [String] {
        guard let picture = CIImage(image: image) else { return [] }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: picture) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    /// The QR code on the screen, read as a camera would read it: it is the
    /// address shown with the code shown, and the code it carries signs in
    /// through the same `/login` a typed one does. The Simulator's own
    /// appearance decides light or dark, so one run covers each (after
    /// `simctl ui … appearance dark`); the screenshot's name says which.
    func testTheQRCodeIsTheAddressAndTheCode() async throws {
        continueAfterFailure = false
        let library = try await seed()
        let app = launch(library)
        defer { app.terminate() }
        let appearance = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? "dark" : "light"
        openTransfer(in: app)
        let (shownHost, port, code) = try shown(in: app)
        let picture = any("wifi-qr", in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: 10), "no QR code on the transfer's screen")
        XCTAssertFalse(picture.label.isEmpty, "the QR code has no name for VoiceOver")
        let expected = "http://\(shownHost):\(port)/#\(code)"
        XCTAssertEqual(Self.readQR(picture.screenshot().image), [expected], "the QR code does not read (\(appearance))")
        snap(app, "qr-\(appearance)")

        // What the page does with a scanned link: the code after "#", sent to /login.
        let scanned = try XCTUnwrap(TransferLink.code(in: expected))
        let token = try await signIn(scanned, host: "127.0.0.1", port: port)
        let items = await send("GET", "/items", host: "127.0.0.1", port: port, cookie: token)
        XCTAssertEqual(items.status, 200, "the code the QR carries did not open the library")
        // The page a camera lands on is the bare one: no code in what is asked for.
        let page = await send("GET", "/", host: "127.0.0.1", port: port)
        XCTAssertEqual(page.status, 200)
    }
}
