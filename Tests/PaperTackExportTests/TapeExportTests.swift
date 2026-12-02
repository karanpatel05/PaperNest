import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackExport

/// Tape is a study aid on the screen. A page leaving the app is written
/// without it, so the notes print and share whole.
@Suite struct TapeExportTests {
    private func taped(_ fixture: ExportFixture) async throws -> [Page] {
        let (item, pages) = try await fixture.importPDF(["Mitochondria is the powerhouse"])
        try await fixture.store.saveObject(PageObject(pageID: pages[0].id, zKey: "t", payload: .ink(InkStroke(
            tool: .highlighter, color: RGBAColor(red: 0.95, green: 0.7, blue: 0.15), width: 30,
            points: [InkPoint(x: 60, y: 134), InkPoint(x: 400, y: 134)], cap: .flat, isTape: true)), modifiedAt: Date()))
        return try await fixture.store.pages(of: item.id)
    }

    @Test func aPDFExportHasNoTapeAndKeepsThePageAsItCame() async throws {
        let fixture = try ExportFixture()
        let pages = try await taped(fixture)
        let output = try await fixture.exporter.export(itemName: "Notes", pages: pages, options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        #expect(pdf.page(at: 0)?.string?.contains("Mitochondria") == true)
        // Tape is the only mark, so the page goes out as the file it came in as.
        let source = try await fixture.store.assetData(try #require({ () -> AssetID? in
            if case .pdfPage(let id, _) = pages[0].content { return id }; return nil
        }())).0
        #expect(try Data(contentsOf: output.files[0]) == source)
    }

    @Test func aPictureExportShowsTheWordsNotTheTape() async throws {
        let fixture = try ExportFixture()
        let pages = try await taped(fixture)
        let output = try await fixture.exporter.export(itemName: "Notes", pages: pages,
                                                       options: ExportOptions(format: .png, imageDPI: 72))
        defer { output.removeTemporaryFiles() }
        let source = try #require(CGImageSourceCreateWithURL(output.files[0] as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let scale = Double(image.width) / 612
        var amber = 0
        for x in stride(from: 80.0, through: 380, by: 10) {
            let o = Int(134 * scale) * ctx.bytesPerRow + Int(x * scale) * 4
            if data[o] > 200, data[o + 1] > 140, data[o + 1] < 210, data[o + 2] < 100 { amber += 1 }
        }
        #expect(amber == 0, "the tape was exported")
    }
}
