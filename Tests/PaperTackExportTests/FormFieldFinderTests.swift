import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PaperTackCore
@testable import PaperTackRender
import PaperTackStore
import PaperTackTestSupport

/// A form printed flat, found from the page's own words and pixels: the
/// blanks of a real PDF with their labels, nothing on a page of document
/// furniture, the same blanks on a scan with no words to read, and typing
/// into one leaving the rest where they were.
@Suite struct FormFieldFinderTests {
    private func library() throws -> (URL, LibraryStore, PageRenderer) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FormFields-\(UUID().uuidString)")
        let store = try LibraryStore(directory: url)
        return (url, store, PageRenderer(store: store))
    }

    private func document(_ store: LibraryStore, pdf data: Data) async throws -> [Page] {
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Form.pdf")
        let item = try await store.createItem(kind: .document, name: "Form", pages: (0..<2).map {
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: $0))
        }, assets: [asset])
        return try await store.pages(of: item.id)
    }

    @Test func aFlatFormsBlanksAreFoundWithTheirLabels() async throws {
        let (url, store, renderer) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await document(store, pdf: SyntheticDocuments.flatFormPDF())
        let fields = try await renderer.detectFormFields(on: pages[0])
        #expect(fields.filter { $0.kind == .text }.map(\.label) == ["Full name", "Date", "Email"], "\(fields)")
        #expect(fields.filter { $0.kind == .checkbox }.map(\.label) == ["Yes", "No"], "\(fields)")
        // "Full name:" sits on the line drawn at 647 points up a 792-point
        // page: 145 down, in source space.
        let name = try #require(fields.first { $0.label == "Full name" })
        #expect(abs(name.frame.maxY - 145) < 2 && abs(name.frame.minX - 140) < 2, "\(name.frame)")
        let yes = try #require(fields.first { $0.label == "Yes" })
        #expect(abs(yes.frame.midX - 77) < 2 && abs(yes.frame.midY - (792 - 524)) < 2, "\(yes.frame)")
    }

    /// An underlined heading, a divider and a table with words in every row
    /// are not blanks.
    @Test func aPageOfDocumentFurnitureHasNone() async throws {
        let (url, store, renderer) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await document(store, pdf: SyntheticDocuments.flatFormPDF())
        let fields = try await renderer.detectFormFields(on: pages[1])
        #expect(fields.isEmpty, "\(fields)")
    }

    /// The form as a scan: a picture with a little noise and no words. The
    /// same blanks, with nothing to name them.
    @Test func aScannedFormsBlanksAreFoundWithoutLabels() async throws {
        let (url, store, renderer) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let scan = try #require(Self.scan(of: SyntheticDocuments.flatFormPDF(), page: 1))
        let asset = try store.assets.store(scan, kind: .png, originalFilename: "Form.png")
        let item = try await store.createItem(kind: .document, name: "Scan", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .image(asset.id)),
        ], assets: [asset])
        let page = try #require(try await store.pages(of: item.id).first)
        let fields = try await renderer.detectFormFields(on: page)
        #expect(fields.filter { $0.kind == .text }.count == 3, "\(fields)")
        #expect(fields.filter { $0.kind == .checkbox }.count == 2, "\(fields)")
        #expect(fields.allSatisfy { $0.label == nil }, "no words, no labels")
    }

    /// Words typed into one blank are PaperTack's, not the paper's: the
    /// blanks are found as before, in the same order.
    @Test func typingIntoABlankLeavesTheOthersWhereTheyWere() async throws {
        let (url, store, renderer) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await document(store, pdf: SyntheticDocuments.flatFormPDF())
        let before = try await renderer.detectFormFields(on: pages[0])
        let name = try #require(before.first { $0.label == "Full name" })
        _ = try await store.placeText("Ana Lopez", on: pages[0].id, frame: name.frame, fontSize: 12, color: .black,
                                      alignment: .leading)
        let page = try #require(try await store.pages(of: pages[0].itemID).first)
        #expect(try await renderer.detectFormFields(on: page) == before)
    }

    /// A tick placed in a box draws in it, whatever font has the mark.
    @Test func aTickDrawsInItsBox() async throws {
        let (url, store, renderer) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let pages = try await document(store, pdf: SyntheticDocuments.flatFormPDF())
        let yes = try #require(try await renderer.detectFormFields(on: pages[0]).first { $0.label == "Yes" })
        func ink() async throws -> Int {
            let page = try #require(try await store.pages(of: pages[0].itemID).first)
            let image = try await renderer.renderImage(page, pixelsPerPoint: 2)
            let raster = try PageRenderer.luminance(of: image, pixelsPerPoint: 2)
            let inside = yes.frame.insetBy(dx: 2, dy: 2)
            var dark = 0
            for y in Int(inside.minY * 2)..<Int(inside.maxY * 2) {
                for x in Int(inside.minX * 2)..<Int(inside.maxX * 2) where raster.luminance[y * raster.width + x] < 170 { dark += 1 }
            }
            return dark
        }
        let before = try await ink()
        let place = yes.placement
        _ = try await store.placeText(DetectedFormField.tick, on: pages[0].id, frame: place.frame, fontSize: place.fontSize,
                                      color: .black, alignment: .center)
        let after = try await ink()
        #expect(before == 0 && after > 20, "inside the box: \(before) dark pixels before, \(after) after")
    }

    @Test func aNotebookPageHasNone() async throws {
        let (url, store, renderer) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let book = try await store.createItem(kind: .notebook, name: "Notes", pages: [], assets: [])
        let page = try await store.addNotebookPage(.lined, to: book.id, after: nil).page
        #expect(try await renderer.detectFormFields(on: page).isEmpty)
    }

    /// `page` (from 1) of a PDF drawn at 150 dots an inch, with a little
    /// grey noise, as a PNG.
    static func scan(of pdf: Data, page number: Int) -> Data? {
        guard let document = CGDataProvider(data: pdf as CFData).flatMap(CGPDFDocument.init),
              let page = document.page(at: number) else { return nil }
        let scale: CGFloat = 150 / 72
        let width = Int(612 * scale), height = Int(792 * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.drawPDFPage(page)
        // Specks of grey, as paper and a scanner leave.
        var generator = SystemRandomNumberGenerator()
        context.setFillColor(gray: 0.75, alpha: 1)
        for _ in 0..<1500 {
            context.fill(CGRect(x: CGFloat.random(in: 0..<612, using: &generator),
                                y: CGFloat.random(in: 0..<792, using: &generator), width: 0.5, height: 0.5))
        }
        guard let image = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}
