import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// The papers of 2026-12-01 as an exported PDF draws them: a dashed grid's
/// lines break where plain grid's do not, and a daily planner's header band
/// is tinted. Read back by drawing the exported page into pixels.
@Suite struct PaperExportTests {
    private let scale: CGFloat = 2

    /// The first page of a one-page notebook of `paper`, exported as a PDF and
    /// drawn into pixels at twice its size (grey, one byte a pixel).
    private func pixels(of paper: PageTemplate) async throws -> (bytes: [UInt8], width: Int) {
        let fixture = try ExportFixture()
        let item = try await fixture.store.createItem(kind: .notebook, name: "Paper", pages: [
            .init(sourceSize: LibraryStore.notebookPageSize, content: .template(paper)),
        ], assets: [])
        let pages = try await fixture.store.pages(of: item.id)
        let output = try await fixture.exporter.export(itemName: "Paper", pages: pages,
                                                       options: ExportOptions(format: .pdf, paperSize: .original))
        defer { output.removeTemporaryFiles() }
        let data = try Data(contentsOf: output.files[0])
        let page = try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width * scale), height = Int(box.height * scale)
        var bytes = [UInt8](repeating: 255, count: width * height)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.drawPDFPage(page)
            return true
        }
        #expect(drawn)
        return (bytes, width)
    }

    /// How dark the page is at (`x`, `y`) in its own points, from the top
    /// left: 0 is white. The darker of two neighbouring pixel columns, so a
    /// thin line between them still counts.
    private func ink(_ image: (bytes: [UInt8], width: Int), x: CGFloat, y: CGFloat) -> Int {
        let row = Int(y * scale), column = Int(x * scale)
        return [column - 1, column].map { 255 - Int(image.bytes[row * image.width + $0]) }.max() ?? 0
    }

    @Test func aDashedGridsLinesBreakWherePlainGridsDoNot() async throws {
        let dashed = try await pixels(of: .dashedGrid)
        let plain = try await pixels(of: .grid)
        // Down a vertical line, every half point from 30 to 90: away from the
        // horizontal lines that cross it.
        let samples = stride(from: CGFloat(30.25), to: 90, by: 0.5).filter { $0.truncatingRemainder(dividingBy: 20) > 1.5 && $0.truncatingRemainder(dividingBy: 20) < 18.5 }
        let dashedInk = samples.map { ink(dashed, x: 20, y: $0) }
        let plainInk = stride(from: CGFloat(30.25), to: 90, by: 0.5).filter { $0.truncatingRemainder(dividingBy: 18) > 1.5 && $0.truncatingRemainder(dividingBy: 18) < 16.5 }
            .map { ink(plain, x: 18, y: $0) }
        #expect(plainInk.allSatisfy { $0 > 10 }, "plain grid's line has a gap: \(plainInk)")
        #expect(dashedInk.contains { $0 > 10 } && dashedInk.contains { $0 <= 2 }, "no dash: \(dashedInk)")
    }

    @Test func aDailyPlannersHeaderBandIsTinted() async throws {
        let daily = try await pixels(of: .daily)
        let band = ink(daily, x: 400, y: 30), below = ink(daily, x: 400, y: 68)
        #expect(band > 3, "the band is not tinted: \(band)")
        #expect(below <= 1, "below the band is not paper: \(below)")
    }
}
