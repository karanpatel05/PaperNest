import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperTackTestSupport
@testable import PaperTackRender

/// A PDF's layers: listed as the file arranges them, whichever way it keeps
/// its view of them, and shown or hidden by a copy that Core Graphics draws
/// as chosen, the original's bytes untouched at its front.
@Suite struct PDFLayersTests {
    private enum Seen: Equatable { case red, green, blue, grey, other }

    /// What the page shows at the middle of each layer's square.
    private func seen(_ data: Data) throws -> [Seen] {
        let provider = try #require(CGDataProvider(data: data as CFData))
        let document = try #require(CGPDFDocument(provider))
        let page = try #require(document.page(at: 1))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 1200,
                                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 100))
        ctx.drawPDFPage(page)
        let pixels = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        return [50, 150, 250].map { x in
            let at = (50 * 300 + x) * 4
            let (r, g, b) = (Int(pixels[at]), Int(pixels[at + 1]), Int(pixels[at + 2]))
            switch (r > 200, g > 200, b > 200) {
            case (true, false, false): return .red
            case (false, true, false): return .green
            case (false, false, true): return .blue
            case (true, true, true) where abs(r - g) < 12 && abs(g - b) < 12 && r < 245: return .grey
            default: return .other
            }
        }
    }

    @Test(arguments: SyntheticLayerLayout.allCases)
    func eachWayOfKeepingTheViewIsListed(_ layout: SyntheticLayerLayout) throws {
        let list = try #require(PDFLayers.list(in: SyntheticDocuments.layeredPDF(layout)))
        let names = layout == .objectStreams ? ["Walls", "Câblage", "Notes 2"] : SyntheticDocuments.layerNames
        #expect(list.layers.map(\.name) == names, "the update's new name wins over the packed one")
        #expect(list.layers.map(\.index) == [0, 1, 2])
        #expect(list.layers.map(\.depth) == [0, 1, 1], "Câblage under Walls, Notes under its label")
        #expect(list.layers.map(\.isVisibleByDefault) == [true, false, true])
        #expect(list.layers.map(\.isLocked) == [false, false, true])
        #expect(list.hiddenByDefault == [1])
        #expect(list.canChange)
    }

    @Test(arguments: SyntheticLayerLayout.allCases)
    func aCopyShowsWhatWasChosen(_ layout: SyntheticLayerLayout) throws {
        let original = SyntheticDocuments.layeredPDF(layout)
        #expect(try seen(original) == [.red, .grey, .blue], "as the file has it: Câblage hidden")
        let cases: [(Set<Int>, [Seen])] = [([], [.red, .green, .blue]), ([0], [.grey, .green, .blue]),
                                           ([0, 1, 2], [.grey, .grey, .grey]), ([2], [.red, .green, .grey])]
        for (hidden, expected) in cases {
            let copy = try #require(PDFLayers.showing(original, hidden: hidden))
            #expect(try seen(copy) == expected, "\(layout), hiding \(hidden.sorted())")
            #expect(copy.starts(with: original), "the original's bytes, untouched, then the update")
            // Read back through its own newest section, not repaired: an
            // update of the same kind as the file's last, pointing at it.
            let before = try #require(PDFObjectFile(original)), after = try #require(PDFObjectFile(copy))
            #expect(after.lastSectionIsStream == before.lastSectionIsStream)
            #expect(after.trailer["Prev"] == .number(String(before.lastSection)))
            #expect(after.trailer["Root"] == before.trailer["Root"])
            let relisted = try #require(PDFLayers.list(in: copy))
            #expect(relisted.hiddenByDefault == hidden, "the copy's own default is the choice")
            #expect(relisted.layers.map(\.isLocked) == [false, false, true], "the rest of the view kept")
        }
    }

    /// Only the object holding the view is written again, and its automatic
    /// states go with it, so they cannot undo the choice.
    @Test func onlyTheViewsObjectIsWrittenAgain() throws {
        for (layout, number) in [(SyntheticLayerLayout.direct, 1), (.indirectProperties, 8), (.indirectView, 8)] {
            let original = SyntheticDocuments.layeredPDF(layout)
            let copy = try #require(PDFLayers.showing(original, hidden: [0]))
            let update = String(decoding: copy.dropFirst(original.count), as: UTF8.self)
            #expect(update.hasPrefix("\(number) 0 obj\n"), "\(layout): \(update.prefix(40))")
            #expect(update.components(separatedBy: " obj\n").count == 2, "\(layout): one object")
            #expect(!update.contains("/AS"), "\(layout)")
            #expect(update.contains("/OFF [5 0 R]"), "\(layout)")
        }
        let packed = SyntheticDocuments.layeredPDF(.objectStreams)
        let copy = try #require(PDFLayers.showing(packed, hidden: [1]))
        let update = String(decoding: copy.dropFirst(packed.count), as: UTF8.self)
        #expect(update.hasPrefix("1 0 obj\n"), "the catalog, out of its object stream")
        #expect(update.contains("/Type /XRef") && update.contains("/Prev "), "a cross-reference stream, as the file's last was")
    }

    @Test func aPDFWithoutLayersHasNone() {
        #expect(PDFLayers.list(in: SyntheticDocuments.textPDF(pages: ["Plain"])) == nil)
        #expect(PDFLayers.showing(SyntheticDocuments.textPDF(pages: ["Plain"]), hidden: []) == nil)
    }

    /// A broken cross-reference: Core Graphics repairs it to draw and list
    /// the layers, but nothing here writes an update to a file it cannot
    /// read whole.
    @Test func aFileThatCannotBeReadWholeIsListedButNotChanged() throws {
        var text = String(decoding: SyntheticDocuments.layeredPDF(.direct), as: UTF8.self)
        let marker = try #require(text.range(of: "startxref\n", options: .backwards))
        text.replaceSubrange(marker.upperBound..<text.endIndex, with: "99999\n%%EOF\n")
        let broken = Data(text.utf8)
        #expect(PDFLayers.showing(broken, hidden: []) == nil)
        if let list = PDFLayers.list(in: broken) { #expect(!list.canChange) }
    }

    @Test func anEncryptedFileIsNotChanged() throws {
        let document = try #require(PDFDocument(data: SyntheticDocuments.layeredPDF(.direct)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("layers-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(document.write(to: url, withOptions: [.ownerPasswordOption: "owner-only", .userPasswordOption: ""]))
        let encrypted = try Data(contentsOf: url)
        #expect(PDFObjectFile(encrypted)?.isEncrypted != false)
        #expect(PDFLayers.showing(encrypted, hidden: []) == nil)
        if let list = PDFLayers.list(in: encrypted) { #expect(!list.canChange) }
    }

    // MARK: Reading the file's own syntax

    @Test func aDictionaryGoesBackOutAsItCameIn() throws {
        let text = #"<< /Name (a >> b \) c) /Hex <FEFF0041> /Kids [1 0 R 2 0 R] /N 3 /F 1.5 /B true /Z null /Sub << /K /V#20W >> >>"#
        var parser = PDFParser(bytes: Array(text.utf8), at: 0)
        let value = try #require(parser.value()?.dictionary)
        #expect(value["Name"] == .string(#"(a >> b \) c)"#))
        #expect(value["Kids"] == .array([.reference(number: 1, generation: 0), .reference(number: 2, generation: 0)]))
        #expect(value["Sub"]?.dictionary?["K"] == .name("/V#20W"))
        var again = PDFParser(bytes: Array(value.text.utf8), at: 0)
        #expect(again.value()?.dictionary == value)
    }

    @Test func eachPNGPredictorIsUndone() {
        // Two rows of three bytes, bytes per pixel 1: None, then Up; Sub,
        // then Average; Paeth on its own.
        #expect(PDFObjectFile.undoPNGPredictor([0, 1, 2, 3, 2, 1, 1, 1], columns: 3, bytesPerPixel: 1) == [1, 2, 3, 2, 3, 4])
        #expect(PDFObjectFile.undoPNGPredictor([1, 5, 1, 1, 3, 0, 0, 0], columns: 3, bytesPerPixel: 1) == [5, 6, 7, 2, 4, 5])
        #expect(PDFObjectFile.undoPNGPredictor([4, 9, 1, 1], columns: 3, bytesPerPixel: 1) == [9, 10, 11])
        #expect(PDFObjectFile.undoPNGPredictor([7, 0, 0, 0], columns: 3, bytesPerPixel: 1) == nil, "no such predictor")
    }
}
