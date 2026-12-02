import CoreGraphics
import Foundation
import ImageIO
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// Document Properties' summary: the pages counted by what they are made of,
/// each original once, and the page size said as people say it.
@MainActor @Suite struct DocumentPropertiesTests {
    private func store() throws -> (URL, LibraryStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackProperties-\(UUID())")
        return (root, try LibraryStore(directory: root))
    }

    private func png() -> Data {
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    @Test func aDocumentOfAPDFAndAPictureIsSummed() async throws {
        let (root, store) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        let pdf = try store.assets.store(SyntheticDocuments.textPDF(pages: ["One", "Two"]), kind: .pdf, originalFilename: "Report.pdf")
        let picture = try store.assets.store(png(), kind: .png, originalFilename: "scan.png")
        let item = try await store.createItem(kind: .document, name: "Report", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(pdf.id, index: 0)),
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(pdf.id, index: 1)),
            .init(sourceSize: CGSize(width: 612, height: 792), content: .image(picture.id)),
        ], assets: [pdf, picture])
        let summary = await DocumentPropertiesSummary.load(item: item, pages: try await store.pages(of: item.id), store: store)
        #expect(summary.name == "Report")
        #expect(summary.pageCount == 3)
        #expect(summary.pageSize == CGSize(width: 612, height: 792))
        #expect(summary.pictures == 1)
        #expect(summary.paper == 0)
        #expect(summary.librarySize == pdf.byteCount + picture.byteCount, "each original once")
        #expect(summary.sources.count == 1, "one PDF, though two pages come from it")
        let source = try #require(summary.sources.first)
        #expect(source.fileName == "Report.pdf")
        #expect(source.isOnDevice)
        #expect(source.properties?.pageCount == 2)
    }

    @Test func aNotebookIsPaperWithNoPDFAndMixedSizesVary() async throws {
        let (root, store) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try await store.createItem(kind: .notebook, name: "Lectures", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined)),
            .init(sourceSize: CGSize(width: 800, height: 600), content: .template(.grid)),
        ], assets: [])
        let summary = await DocumentPropertiesSummary.load(item: item, pages: try await store.pages(of: item.id), store: store)
        #expect(summary.paper == 2)
        #expect(summary.sources.isEmpty)
        #expect(summary.pageSize == nil, "the pages differ")
        #expect(summary.librarySize == 0)
    }

    @Test func aPageSizeIsSaidInTheLocalesUnitAndNamedWhenStandard() {
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        }
        let letter = plain(DocumentPropertiesSummary.describe(CGSize(width: 612, height: 792), usesInches: true,
                                                              locale: Locale(identifier: "en_US")))
        #expect(letter.hasPrefix("8.5 in × 11 in"), "\(letter)")
        #expect(letter.hasSuffix("(\(L10n.paperLetter))"), "\(letter)")
        let a4 = plain(DocumentPropertiesSummary.describe(CGSize(width: 841.89, height: 595.28), usesInches: false,
                                                          locale: Locale(identifier: "fr_FR")))
        #expect(a4.hasPrefix("29,7 cm × 21 cm"), "landscape A4, French decimal mark: \(a4)")
        #expect(a4.hasSuffix("(A4)"), "\(a4)")
        let odd = plain(DocumentPropertiesSummary.describe(CGSize(width: 432, height: 288), usesInches: true,
                                                           locale: Locale(identifier: "en_US")))
        #expect(odd == "6 in × 4 in", "no name for a size that has none: \(odd)")
    }
}
