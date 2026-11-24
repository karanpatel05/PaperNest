import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
@testable import PaperNestRender
import PaperNestTestSupport

/// Editing a PDF's own words, as the renderer sees it: the patches drawn over
/// the old words, kept drawn while the new words are being typed, the old
/// words gone from the page's text, and the replacement's size, style and
/// colours read from the page itself.
@Suite struct TextEditRenderTests {
    private struct Fixture {
        let directory: URL
        let store: LibraryStore
        let renderer: PageRenderer
        let page: Page
    }

    private func fixture(_ pdf: Data) async throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TextEditRender-\(UUID())")
        let store = try LibraryStore(directory: directory)
        let item = try await DocumentImporter(store: store).importItem(.data(pdf, name: "Letter.pdf"))
        let page = try #require(try await store.pages(of: item.id).first)
        return Fixture(directory: directory, store: store, renderer: PageRenderer(store: store), page: page)
    }

    /// One page with `text` in `font` at `size`, on paper of `paper` colour.
    private func pdf(_ text: String, font: String = "Helvetica", size: CGFloat = 18,
                     paper: CGColor? = nil) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        if let paper { ctx.setFillColor(paper); ctx.fill(box) }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.1, green: 0.1, blue: 0.4, alpha: 1),
        ]))
        ctx.textPosition = CGPoint(x: 72, y: 652)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    /// The colour of the pixel at source point `point` in a picture of the page.
    private func pixel(_ image: CGImage, at point: CGPoint, page: Page, pixelsPerPoint: CGFloat) -> RGBAColor {
        let shown = point.applying(page.geometry.sourceToPage)
        let x = Int(shown.x * pixelsPerPoint), y = Int(shown.y * pixelsPerPoint)
        let data = image.dataProvider!.data! as Data
        let offset = y * image.bytesPerRow + x * (image.bitsPerPixel / 8)
        return RGBAColor(red: Double(data[offset]) / 255, green: Double(data[offset + 1]) / 255, blue: Double(data[offset + 2]) / 255)
    }

    private func close(_ a: RGBAColor, _ b: RGBAColor, _ tolerance: Double = 0.04) -> Bool {
        abs(a.red - b.red) < tolerance && abs(a.green - b.green) < tolerance && abs(a.blue - b.blue) < tolerance
    }

    /// The source rectangle of the line's words, as the page's text layout has it.
    private func lineRect(_ f: Fixture) async throws -> CGRect {
        let layout = try await f.renderer.textLayout(for: f.page)
        let line = try #require(layout.lines.first { $0.origin == .embedded })
        let union = line.fragments.reduce(CGRect.null) { rect, fragment in
            rect.union(CGRect(x: fragment.box.x, y: fragment.box.y, width: fragment.box.width, height: fragment.box.height))
        }
        return CGRect(x: union.minX * f.page.sourceSize.width, y: union.minY * f.page.sourceSize.height,
                      width: union.width * f.page.sourceSize.width, height: union.height * f.page.sourceSize.height)
    }

    @Test func aPatchHidesTheWordsUnderItEvenWhileTheBoxIsHidden() async throws {
        let f = try await fixture(pdf("Total due 40"))
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let line = try await lineRect(f)
        let red = RGBAColor(red: 0.9, green: 0.1, blue: 0.1)
        let cover = TextEdit.coverRect(forLine: line)
        let result = try await f.store.placeTextEdit(TextBox(frame: line, text: "Total due 45", fontSize: 18,
                                                             covers: [TextCover(rect: cover, color: red)]),
                                                     on: f.page.id)
        let page = result.page
        let centre = CGPoint(x: cover.midX, y: cover.minY + 1)
        let drawn = try await f.renderer.renderImage(page, pixelsPerPoint: 2)
        #expect(close(pixel(drawn, at: centre, page: page, pixelsPerPoint: 2), red), "the patch is not drawn")
        // Hidden for typing or dragging, the box's words go; its patch stays.
        let hidden = try await f.renderer.renderImage(page, pixelsPerPoint: 2, excludingObjectIDs: [result.object.id])
        #expect(close(pixel(hidden, at: centre, page: page, pixelsPerPoint: 2), red), "the old words show while typing")
    }

    @Test func coveredWordsLeaveThePagesTextAndTheNewOnesAreFound() async throws {
        let f = try await fixture(pdf("Total due 40"))
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let line = try await lineRect(f)
        _ = try await f.store.placeTextEdit(TextBox(frame: line, text: "Total due 45", fontSize: 18,
                                                    covers: [TextCover(rect: TextEdit.coverRect(forLine: line),
                                                                       color: RGBAColor(red: 1, green: 1, blue: 1))]),
                                            on: f.page.id)
        let page = try #require(try await f.store.page(f.page.id))
        let layout = try await f.renderer.textLayout(for: page)
        #expect(!layout.lines.contains { $0.origin == .embedded }, "the old words are still in the text")
        #expect(layout.text.contains("Total due 45"))
        let found = Found()
        try await f.renderer.searchTexts(for: [page]) { _, text in found.add(text) }
        #expect(found.first?.folded.contains("40") == false, "find still finds the old figure")
        #expect(found.first?.folded.contains("45") == true)
    }

    @Test func theProposalReadsTheFontAndColoursFromThePage() async throws {
        let f = try await fixture(pdf("Invoice total 40", font: "TimesNewRomanPS-BoldMT", size: 14,
                                      paper: CGColor(red: 0.98, green: 0.94, blue: 0.82, alpha: 1)))
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let line = try await lineRect(f)
        let normalized = NormalizedRect.exact(x: line.minX / f.page.sourceSize.width, y: line.minY / f.page.sourceSize.height,
                                              width: line.width / f.page.sourceSize.width,
                                              height: line.height / f.page.sourceSize.height)
        let box = try await f.renderer.textEditProposal(for: f.page, text: "Invoice total 40", lineBoxes: [normalized])
        #expect(box.text == "Invoice total 40")
        #expect(abs(box.fontSize - 14) < 1.5, "size \(box.fontSize)")
        #expect(box.fontFamily == .serif)
        #expect(box.isBold)
        #expect(!box.isItalic)
        #expect(close(box.color, RGBAColor(red: 0.1, green: 0.1, blue: 0.4), 0.08), "ink \(box.color)")
        let covers = try #require(box.covers)
        #expect(covers.count == 1)
        #expect(covers[0].rect.contains(line))
        #expect(close(covers[0].color, RGBAColor(red: 0.98, green: 0.94, blue: 0.82)), "paper \(covers[0].color)")
        #expect(box.frame.minX <= line.minX + 0.5 && box.frame.minY <= line.minY + 0.5)
    }

    @Test func aWhitePagesPatchIsWhite() async throws {
        let f = try await fixture(SyntheticDocuments.textPDF(pages: ["Plain words here"]))
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let line = try await lineRect(f)
        let normalized = NormalizedRect.exact(x: line.minX / f.page.sourceSize.width, y: line.minY / f.page.sourceSize.height,
                                              width: line.width / f.page.sourceSize.width,
                                              height: line.height / f.page.sourceSize.height)
        let box = try await f.renderer.textEditProposal(for: f.page, text: "Plain words here", lineBoxes: [normalized])
        #expect(box.covers.map { $0.allSatisfy { close($0.color, RGBAColor(red: 1, green: 1, blue: 1)) } } == true)
        #expect(box.fontFamily == .sans)
        #expect(abs(box.fontSize - 18) < 1.5)
    }
}

/// What a search pass reported, collected across its callbacks.
private final class Found: @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [PageSearchText] = []
    func add(_ text: PageSearchText) { lock.lock(); texts.append(text); lock.unlock() }
    var first: PageSearchText? { lock.lock(); defer { lock.unlock() }; return texts.first }
}
