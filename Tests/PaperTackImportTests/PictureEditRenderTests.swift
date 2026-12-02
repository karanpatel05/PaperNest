import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackStore
@testable import PaperTackRender

/// Pictures inside a PDF page, as the renderer finds and lifts them for
/// Edit Picture: where each one is drawn, its pixels, and the paper around it.
@Suite struct PictureEditRenderTests {
    /// A 120 × 90 picture, left half red and right half blue.
    private func picture() -> CGImage {
        let ctx = CGContext(data: nil, width: 120, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
        ctx.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 60, y: 0, width: 60, height: 90))
        return ctx.makeImage()!
    }

    /// A page with words and, at `rect` in PDF space (y up), the picture —
    /// drawn inside a saved, moved graphics state, as most writers do.
    private func pdf(pictureAt rect: CGRect?, paper: CGColor? = nil, fullPage: Bool = false) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        if let paper { ctx.setFillColor(paper); ctx.fill(box) }
        if fullPage { ctx.draw(picture(), in: box) }
        if let rect {
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: rect.width / 120, y: rect.height / 90)
            ctx.draw(picture(), in: CGRect(x: 0, y: 0, width: 120, height: 90))
            ctx.restoreGState()
        }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Caption words", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 14, nil)]))
        ctx.textPosition = CGPoint(x: 72, y: 720)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    private func open(_ pdf: Data) async throws -> (URL, LibraryStore, PageRenderer, Page) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PictureEdit-\(UUID())")
        let store = try LibraryStore(directory: directory)
        let item = try await DocumentImporter(store: store).importItem(.data(pdf, name: "Flyer.pdf"))
        let page = try #require(try await store.pages(of: item.id).first)
        return (directory, store, PageRenderer(store: store), page)
    }

    @Test func aPictureIsFoundWhereItIsDrawn() async throws {
        let (dir, _, renderer, page) = try await open(pdf(pictureAt: CGRect(x: 100, y: 400, width: 200, height: 150)))
        defer { try? FileManager.default.removeItem(at: dir) }
        let found = try await renderer.pictures(on: page)
        #expect(found.count == 1)
        let rect = try #require(found.first).denormalized(in: page.sourceSize)
        // y down from the top: 792 − (400 + 150) = 242.
        #expect(abs(rect.minX - 100) < 0.5 && abs(rect.minY - 242) < 0.5, "found at \(rect)")
        #expect(abs(rect.width - 200) < 0.5 && abs(rect.height - 150) < 0.5)
    }

    @Test func aPageOfWordsOrAScanHasNoPicturesToEdit() async throws {
        let (dir, _, renderer, page) = try await open(pdf(pictureAt: nil))
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try await renderer.pictures(on: page).isEmpty)
        let (dir2, _, renderer2, scan) = try await open(pdf(pictureAt: nil, fullPage: true))
        defer { try? FileManager.default.removeItem(at: dir2) }
        #expect(try await renderer2.pictures(on: scan).isEmpty, "a page-sized picture is the page itself")
    }

    @Test func liftingAPictureGivesItsPixelsAndThePaperAround() async throws {
        let cream = CGColor(red: 0.98, green: 0.95, blue: 0.86, alpha: 1)
        let (dir, _, renderer, page) = try await open(pdf(pictureAt: CGRect(x: 100, y: 400, width: 200, height: 150), paper: cream))
        defer { try? FileManager.default.removeItem(at: dir) }
        let picture = try #require(try await renderer.pictures(on: page).first)
        let lift = try await renderer.pictureLift(for: page, picture: picture)
        #expect(abs(lift.frame.minX - 100) < 0.5 && abs(lift.frame.width - 200) < 0.5)
        #expect(lift.cover.rect.contains(lift.frame))
        #expect(abs(lift.cover.color.red - 0.98) < 0.03 && abs(lift.cover.color.blue - 0.86) < 0.03, "paper \(lift.cover.color)")
        let source = try #require(CGImageSourceCreateWithData(lift.png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(abs(Double(image.width) / Double(image.height) - 200.0 / 150) < 0.02, "the picture's shape was not kept")
        #expect(image.width >= 400, "lifted at too low a resolution: \(image.width) px")
        // Red on the left, blue on the right, as drawn.
        let bytes = image.dataProvider!.data! as Data
        func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let o = y * image.bytesPerRow + x * (image.bitsPerPixel / 8)
            return (Double(bytes[o]) / 255, Double(bytes[o + 1]) / 255, Double(bytes[o + 2]) / 255)
        }
        let left = pixel(image.width / 4, image.height / 2), right = pixel(image.width * 3 / 4, image.height / 2)
        #expect(left.0 > 0.7 && left.2 < 0.3, "left \(left)")
        #expect(right.2 > 0.7 && right.0 < 0.3, "right \(right)")
    }
}
