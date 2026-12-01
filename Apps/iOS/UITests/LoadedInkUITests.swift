import XCTest
import PaperNestCore
import PaperNestStore

/// Saved ink stays on the page when a pen is picked up. The PencilKit canvas
/// that comes up with the pen is handed the page's strokes before it is on
/// screen, and PencilKit used to leave them undrawn: in three runs out of
/// four the page went blank the moment the pen was in hand. Each pick-up
/// builds a new canvas, so the pen is picked up three times.
///
/// No `async` `tearDown`: clean-up goes through `addTeardownBlock`.
@MainActor final class LoadedInkUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-loadedink-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func tool(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons[identifier]
        let bar = app.scrollViews["notebook-tool-bar"]
        let reach = bar.frame.intersection(app.windows.firstMatch.frame).insetBy(dx: 10, dy: 0)
        for _ in 0..<8 where button.frame.midX > reach.maxX { bar.swipeLeft() }
        for _ in 0..<8 where button.frame.midX < reach.minX { bar.swipeRight() }
        return button
    }

    /// The colours at points of the page, as fractions of it, from one
    /// picture of it.
    private func colours(at fractions: [CGVector], in app: XCUIApplication) throws -> [(r: Int, g: Int, b: Int)] {
        let image = try XCTUnwrap(app.images["document-page-image"].screenshot().image.cgImage)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return fractions.map { fraction in
            let at = (Int(Double(image.height) * fraction.dy) * image.width + Int(Double(image.width) * fraction.dx)) * 4
            return (Int(pixels[at]), Int(pixels[at + 1]), Int(pixels[at + 2]))
        }
    }

    func testSavedInkStaysOnThePageEachTimeThePenIsPickedUp() async throws {
        let directory = URL(fileURLWithPath: "/tmp/papernest-loadedink-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await store.createItem(kind: .notebook, name: "Saved Ink", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let pageID = try await store.pages(of: item.id)[0].id
        // A plain blue line across the middle, wide enough for PencilKit to
        // draw at a phone's scale (`InkConversion.minimumPencilKitSize`).
        let line = InkStroke(tool: .pen, color: RGBAColor(red: 0.1, green: 0.3, blue: 0.9), width: 6,
                             points: [InkPoint(x: 150, y: 340, time: 0), InkPoint(x: 300, y: 340, time: 0.1),
                                      InkPoint(x: 450, y: 340, time: 0.2)])
        try await store.saveObject(PageObject(pageID: pageID, zKey: "a", payload: .ink(line), modifiedAt: Date()))

        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Saved Ink", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["studio-tool-select"].waitForExistence(timeout: 30), "the notebook did not open")

        /// Whether the line shows: the darkest blue across where it runs.
        func drawn() throws -> Bool {
            let across = stride(from: -0.01, through: 0.01, by: 0.002).map { CGVector(dx: 0.5, dy: 0.425 + $0) }
            return try colours(at: across, in: app).contains { $0.r < 110 && $0.b > 170 }
        }
        func waitUntilDrawn() throws -> Bool {
            for _ in 0..<25 {
                if try drawn() { return true }
                usleep(200_000)
            }
            return false
        }
        XCTAssertTrue(try waitUntilDrawn(), "the saved line is not on the page with Select in hand")

        /// Waits for a tool to show as in hand: under load a tap is answered
        /// late, and is never repeated (a second tap opens its settings).
        func waitUntilSelected(_ identifier: String) -> Bool {
            let button = app.buttons[identifier]
            for _ in 0..<50 where button.value as? String != "Selected" { usleep(200_000) }
            return button.value as? String == "Selected"
        }
        for round in 1...3 {
            tool("studio-tool-pen", in: app).tap()
            XCTAssertTrue(waitUntilSelected("studio-tool-pen"), "round \(round): the pen is not in hand")
            XCTAssertTrue(app.descendants(matching: .any)["ink-canvas"].firstMatch.waitForExistence(timeout: 5),
                          "round \(round): no canvas with the pen in hand")
            let shown = try waitUntilDrawn()
            if !shown { snap(app, "pen-round-\(round)") }
            XCTAssertTrue(shown, "round \(round): the saved line went when the pen was picked up")
            tool("studio-tool-select", in: app).tap()
            XCTAssertTrue(waitUntilSelected("studio-tool-select"), "round \(round): Select is not in hand")
            XCTAssertTrue(try waitUntilDrawn(), "round \(round): the saved line is not back with Select")
        }
        snap(app, "after")
        let saved = try await store.objects(on: pageID)
        XCTAssertEqual(saved.count, 1, "picking up the pen changed the saved ink")
    }
}
