import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
@testable import PaperNestRender
import PaperNestTestSupport

/// Tape on the screen: an opaque strip over the words, gone when revealed.
@Suite struct TapeRenderTests {
    private let amber = RGBAColor(red: 0.95, green: 0.7, blue: 0.15)

    private func pixel(_ image: CGImage, at point: CGPoint, ppp: CGFloat) -> RGBAColor {
        let data = image.dataProvider!.data! as Data
        let o = Int(point.y * ppp) * image.bytesPerRow + Int(point.x * ppp) * (image.bitsPerPixel / 8)
        return RGBAColor(red: Double(data[o]) / 255, green: Double(data[o + 1]) / 255, blue: Double(data[o + 2]) / 255)
    }

    @Test func tapeHidesTheWordsUnderItUntilRevealed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TapeRender-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let item = try await DocumentImporter(store: store).importItem(
            .data(SyntheticDocuments.textPDF(pages: ["Mitochondria is the powerhouse"]), name: "Notes.pdf"))
        let page = try #require(try await store.pages(of: item.id).first)
        // Over the first line, which sits about 125–145 points down.
        let tape = PageObject(pageID: page.id, zKey: "t", payload: .ink(InkStroke(
            tool: .highlighter, color: amber, width: 30,
            points: [InkPoint(x: 60, y: 134), InkPoint(x: 400, y: 134)], cap: .flat, isTape: true)), modifiedAt: Date())
        try await store.saveObject(tape)
        let current = try #require(try await store.page(page.id))
        let renderer = PageRenderer(store: store)

        let shown = try await renderer.renderImage(current, pixelsPerPoint: 2)
        // Every pixel along the middle of the strip is tape, stripes and all:
        // nothing of the black words shows through.
        for x in stride(from: 80, through: 380, by: 20) {
            let p = pixel(shown, at: CGPoint(x: Double(x), y: 134), ppp: 2)
            #expect(p.red > 0.85 && p.green > 0.6 && p.blue < 0.5, "at x \(x): \(p)")
        }
        let revealed = try await renderer.renderImage(current, pixelsPerPoint: 2, excludingObjectIDs: [tape.id])
        let under = (80...380).map { pixel(revealed, at: CGPoint(x: Double($0), y: 134), ppp: 2) }
        #expect(under.contains { $0.red < 0.3 && $0.green < 0.3 && $0.blue < 0.3 }, "the words are not there when revealed")
        let paper = try await renderer.renderImage(current, pixelsPerPoint: 2, includingTape: false)
        #expect(pixel(paper, at: CGPoint(x: 300, y: 125), ppp: 2).blue > 0.8, "tape drawn in a picture that leaves the app")
    }
}
