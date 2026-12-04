import QuickLookThumbnailing
import XCTest
import PaperTackCore
import PaperTackStore

/// Pictures of file items on iPhone and iPad: what this Simulator's own Quick
/// Look draws for each kind of file when asked the way the app asks (a hard
/// link named as the file was, never the stored `.bin`), and the library's
/// tiles in grid and list with such files in them. A tile's picture is hidden
/// from VoiceOver (the tile is read by its name), so the tiles are judged by
/// their screenshots, which are kept. Sound alone keeps its symbol: Quick
/// Look's answer for it here is a generic music-note square.
@MainActor final class FilePicturesUITests: XCTestCase {
    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

    private struct Sample {
        let name: String
        let filename: String
        let uti: String
        let data: Data
    }

    private func samples() async throws -> [Sample] {
        [
            Sample(name: "Budget notes", filename: "Budget notes.html", uti: "public.html",
                   data: Data("<html><body><h1>Budget notes</h1><p>Rent, food, travel, books.</p></body></html>".utf8)),
            Sample(name: "Harbour", filename: "Harbour.mov", uti: "com.apple.quicktime-movie",
                   data: try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10)),
            Sample(name: "Talk", filename: "Talk.m4a", uti: "com.apple.m4a-audio",
                   data: try await SyntheticDocuments.taggedAudio(seconds: 2, title: "Talk")),
            Sample(name: "Readings", filename: "Readings.dat", uti: "public.data",
                   data: Data((0..<4096).map { UInt8($0 % 251) })),
        ]
    }

    private func thumbnail(_ url: URL, side: CGFloat = 158) async -> CGSize? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 2,
                                                   representationTypes: .thumbnail)
        // Asked twice at most, a second apart, each given 20 s, as
        // FilePictureCache asks: on a busy Simulator the first answer for a
        // web page was once nothing, and once a request never returned.
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
            if let size = await answer(request, within: 20) { return size }
        }
        return nil
    }

    /// Resumes a continuation once, from whichever side answers first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<CGSize?, Never>?
        init(_ continuation: CheckedContinuation<CGSize?, Never>) { waiting = continuation }
        func finish(_ size: CGSize?) {
            let pending = lock.withLock { () -> CheckedContinuation<CGSize?, Never>? in
                defer { waiting = nil }
                return waiting
            }
            pending?.resume(returning: size)
        }
    }

    /// The picture's size, or nil if there is none or none within `seconds`.
    private func answer(_ request: QLThumbnailGenerator.Request, within seconds: Double) async -> CGSize? {
        await withCheckedContinuation { (continuation: CheckedContinuation<CGSize?, Never>) in
            let once = Once(continuation)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { picture, _ in
                once.finish(picture.map { CGSize(width: $0.cgImage.width, height: $0.cgImage.height) })
            }
            // The request is not `Sendable`. The timer only hands it back to
            // the shared generator to cancel, and nothing changes it after
            // it is made.
            nonisolated(unsafe) let pending = request
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                QLThumbnailGenerator.shared.cancel(pending)
                once.finish(nil)
            }
        }
    }

    /// What Quick Look draws here, asked as `FilePictureCache` asks.
    func testWhatQuickLookDrawsOnThisDevice() async throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pn-ql-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var found: [String: CGSize?] = [:]
        for sample in try await samples() {
            let stored = base.appendingPathComponent("\(sample.name)-stored.bin")
            try sample.data.write(to: stored)
            let folder = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let linked = folder.appendingPathComponent(sample.filename)
            try FileManager.default.linkItem(at: stored, to: linked)
            found[sample.name] = await thumbnail(linked)
            // The sizes the list and Home ask for (FilePictureCache rounds
            // up to 96, 160, 256 or 384 pixels).
            for side: CGFloat in [48, 80] where sample.name == "Budget notes" {
                found["Budget notes at \(Int(side))"] = await thumbnail(linked, side: side)
            }
            let ofTheStoredFile = await thumbnail(stored)
            XCTAssertNil(ofTheStoredFile, "\(sample.name): a picture of the `.bin` itself")
        }
        let summary = found.sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value.map { "\(Int($0.width))×\(Int($0.height))" } ?? "none")" }
            .joined(separator: ", ")
        let note = XCTAttachment(string: summary)
        note.name = "\(device)-quicklook"
        note.lifetime = .keepAlways
        add(note)
        print("FILEPICTURES \(device): \(summary)")
        // Whether it draws web pages here: at any of the sizes asked. Under
        // heavy load the largest has come back empty after both tries while
        // the smaller ones worked (iPhone, 2026-12-01).
        let anyPage = ["Budget notes", "Budget notes at 48", "Budget notes at 80"].contains { found[$0].map { $0 != nil } ?? false }
        XCTAssertTrue(anyPage, "no picture of a web page at any size: \(summary)")
        XCTAssertNil(found["Readings"] ?? nil, "a picture of bytes nothing can read: \(summary)")
    }

    private func seed() async throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/papertack-filepictures-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library")
        let store = try LibraryStore(directory: library)
        for sample in try await samples() {
            let source = base.appendingPathComponent(sample.filename)
            try sample.data.write(to: source)
            let staged = try store.assets.store(contentsOf: source, kind: .file, originalFilename: sample.filename)
            _ = try await store.createFileItem(named: sample.name, asset: staged, uti: sample.uti,
                                               originalFilename: sample.filename)
        }
        return library
    }

    private func launch(_ library: URL, layout: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-libraryLayout", layout]
        app.launch()
        return app
    }

    /// All Documents: the sidebar's row on an iPad, Home's Documents on a phone.
    private func openAllDocuments(in app: XCUIApplication) {
        let row = app.cells.containing(.any, identifier: "sidebar-documents").firstMatch
        let home = app.buttons["home-documents"], files = app.buttons["home-files"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !row.exists, !home.exists, !files.exists { usleep(250_000) }
        if row.exists, row.isHittable { row.tap(); return }
        if home.exists, home.isHittable { home.tap(); return }
        XCTAssertTrue(files.exists, "no way to All Documents")
        files.tap()
        let listed = app.staticTexts["All Documents"].firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 10), "no All Documents under Files")
        listed.tap()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(device)-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let folder = URL(fileURLWithPath: "/tmp/pn-filepictures-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(device)-\(name).png"))
    }

    /// The tiles of four files, in grid and in list, kept as screenshots.
    func testTheTilesOfFilesInGridAndList() async throws {
        continueAfterFailure = false
        let library = try await seed()
        for layout in ["grid", "list"] {
            let app = launch(library, layout: layout)
            if layout == "grid" {
                // Home first: its recent documents use the same pictures.
                let recent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Budget notes")).firstMatch
                if recent.waitForExistence(timeout: 15) {
                    sleep(10)
                    snap("home")
                }
            }
            openAllDocuments(in: app)
            for name in ["Budget notes", "Harbour", "Talk", "Readings"] {
                let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
                XCTAssertTrue(tile.waitForExistence(timeout: 15), "\(name) is not shown in the \(layout)")
            }
            // Pictures are made after the tiles appear, a web page's slowest;
            // nothing is kept between launches. 3 s was too short for the
            // first launch on the iPad (every tile still a symbol).
            sleep(10)
            snap(layout)
            app.terminate()
        }
    }
}
