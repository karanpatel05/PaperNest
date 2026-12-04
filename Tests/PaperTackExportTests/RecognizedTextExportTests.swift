import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
import PaperTackCore
import PaperTackImport
import PaperTackRender
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackExport
#if os(macOS)
import AppKit
#endif

/// Release checklist M4, end to end: a page of printed text in English,
/// French or Spanish is read by the app's recognizer as Recognize Text reads
/// it, and exported.
///
/// - **Searchable PDF:** each word, searched for in the exported file with
///   PDFKit (the engine Preview uses), is found over the place it was
///   printed. The places come from the drawing, not from the recognizer, so
///   the check is independent of what it reports.
/// - **Word** (Word itself is not on this Mac): the editable layout opened
///   with Cocoa's Word reader, the one TextEdit and `textutil` use, gives back
///   the words, accents and all, page by page with the page break between.
///   That reader drops pictures from every Word file, its own included
///   (measured: a file Cocoa wrote with a picture reads back with none), so
///   the picture layout is opened with Quick Look, which draws its first page.
@Suite struct RecognizedTextExportTests {
    static let samples: [String: (language: String, lines: [String], words: [String])] = [
        "en": ("en-US", ["Invoice number 4471, issued on 12 March 2026.", "Keep this receipt for your records.",
                         "Shipping address: 18 Willow Street, Portland."],
               ["Invoice", "receipt", "records", "Willow", "Portland"]),
        "fr": ("fr-FR", ["Facture n° 4471, émise le 12 mars 2026.", "La réunion est déplacée à jeudi.",
                         "Une élève très sûre d’elle a reçu le prix."],
               ["Facture", "émise", "réunion", "déplacée", "élève", "reçu"]),
        "es": ("es-ES", ["Factura emitida el 12 de marzo de 2026.", "La reunión se trasladó al jueves.",
                         "¿Tiene preguntas? Llame al señor Núñez."],
               ["Factura", "reunión", "trasladó", "preguntas", "señor", "Núñez"]),
    ]

    /// A word's place on the page, from the top left, as a fraction of it.
    struct Place { let x: Double, y: Double, width: Double, height: Double
        var midX: Double { x + width / 2 }
        var midY: Double { y + height / 2 }
    }

    /// The lines printed on a Letter page at 200 dpi, as a PNG, and where
    /// each word was drawn.
    static func printedPage(_ lines: [String]) -> (png: Data, places: [String: Place]) {
        let dpi: CGFloat = 200, width = 1700, height = 2200
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 12 * dpi / 72, nil)
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1)] as CFDictionary
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        var places: [String: Place] = [:]
        for (index, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)!)
            let origin = CGPoint(x: dpi, y: CGFloat(height) - dpi - CGFloat(index) * 0.5 * dpi)
            context.textPosition = origin
            CTLineDraw(line, context)
            let ns = text as NSString
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { word, range, _, _ in
                guard let word else { return }
                let start = CTLineGetOffsetForStringIndex(line, range.location, nil)
                let end = CTLineGetOffsetForStringIndex(line, range.location + range.length, nil)
                let top = CGFloat(height) - (origin.y + ascent)
                places[word] = Place(x: Double((origin.x + start) / CGFloat(width)), y: Double(top / CGFloat(height)),
                                     width: Double((end - start) / CGFloat(width)), height: Double((ascent + descent) / CGFloat(height)))
            }
        }
        let png = NSMutableData()
        let destination = CGImageDestinationCreateWithData(png as CFMutableData, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyDPIWidth: 200, kCGImagePropertyDPIHeight: 200] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return (png as Data, places)
    }

    /// The page imported and read as Recognize Text reads it: the source at
    /// 2 points a pixel, the page's language first, the result saved.
    static func importedAndRead(_ f: ExportFixture, _ code: String) async throws -> (Page, [String: Place], [RecognizedLine]) {
        let sample = try #require(samples[code])
        let (png, places) = printedPage(sample.lines)
        let item = try await f.importer.importItem(.data(png, name: "Scan.png"))
        let page = try #require(try await f.store.pages(of: item.id).first)
        let languages = TextRecognizer.supportedLanguages(from: [sample.language] + TextRecognizer.preferredLanguages.filter { $0 != sample.language })
        let image = try #require(try await f.exporter.renderer.renderSourceForRecognition(page, pixelsPerPoint: 2))
        // On the recognizer's own queue, as Recognize Text reads.
        let lines = try await TextRecognizer(languages: languages).recognizeOnADedicatedThread(image, priority: .someoneIsWaiting)
        try await f.store.saveRecognition(PageRecognition(pageID: page.id, sourceRevision: page.revision,
                                                          engineVersion: TextRecognizer.engineVersion, status: .completed,
                                                          languages: languages, lines: lines))
        return (page, places, lines)
    }

    // MARK: - Searchable PDF

    /// Each word, searched for in the exported PDF, is found once, and the
    /// selection sits over the word as printed: its middle within 1% of the
    /// page's width and height of the printed word's middle (about 6 by 8
    /// points on Letter), and about as wide.
    @Test(arguments: ["en", "fr", "es"])
    func eachWordIsFoundWhereItWasPrinted(_ code: String) async throws {
        let f = try ExportFixture()
        let sample = try #require(Self.samples[code])
        let (page, places, lines) = try await Self.importedAndRead(f, code)
        let output = try await f.exporter.export(itemName: "Scan", pages: [page], options: ExportOptions(format: .pdf))
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        let pdfPage = try #require(pdf.page(at: 0))
        let bounds = pdfPage.bounds(for: .mediaBox)
        var worst = (x: 0.0, y: 0.0)
        for word in sample.words {
            let printed = try #require(places[word], "\(word) was not drawn")
            let found = pdf.findString(word, withOptions: [])
            #expect(found.count == 1, "\(code): \"\(word)\" found \(found.count) times; read: \(lines.map(\.text))")
            guard let selection = found.first else { continue }
            let box = selection.bounds(for: pdfPage)
            let midX = (box.midX - bounds.minX) / bounds.width
            let midY = (bounds.maxY - box.midY) / bounds.height
            let offX = abs(midX - printed.midX), offY = abs(midY - printed.midY)
            worst = (max(worst.x, offX * bounds.width), max(worst.y, offY * bounds.height))
            #expect(offX < 0.01 && offY < 0.01,
                    "\(code): \"\(word)\" found at \(midX), \(midY); printed at \(printed.midX), \(printed.midY)")
            #expect(abs(box.width / bounds.width - printed.width) < printed.width * 0.35,
                    "\(code): \"\(word)\" is \(box.width / bounds.width) wide; printed \(printed.width)")
        }
        print(String(format: "ALIGNMENT | %@ | %d words | furthest middle %.1f pt across, %.1f pt down",
                     code, sample.words.count, worst.x, worst.y))
    }

    // MARK: - Word

    #if os(macOS)
    /// Both Word layouts of two read pages, one French and one Spanish: the
    /// editable one through Cocoa's Word reader, the picture one through
    /// Quick Look.
    @Test func bothWordLayoutsOpenOnThisMac() async throws {
        let f = try ExportFixture()
        let (first, _, firstLines) = try await Self.importedAndRead(f, "fr")
        let (second, _, secondLines) = try await Self.importedAndRead(f, "es")
        let pages = [first, second]

        let editable = try await f.exporter.export(itemName: "Letters", pages: pages,
                                                   options: ExportOptions(format: .docx, docxLayout: .editableText))
        defer { editable.removeTemporaryFiles() }
        let text = try NSAttributedString(url: editable.files[0], options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                          documentAttributes: nil).string
        var position = text.startIndex
        for line in (firstLines + secondLines).map(\.text) {
            let found = try #require(text.range(of: line, range: position..<text.endIndex), "\"\(line)\" is not in the Word file, in order")
            position = found.upperBound
        }
        for word in ["émise", "élève", "reçu", "reunión", "Núñez"] {
            #expect(text.contains(word), "\(word) did not survive")
        }
        // The page break, read as one (a form feed), between the two pages' words.
        let lastLine = try #require(firstLines.last).text
        let firstLine = try #require(secondLines.first).text
        let lastOfFirst = try #require(text.range(of: lastLine))
        let firstOfSecond = try #require(text.range(of: firstLine))
        #expect(text[lastOfFirst.upperBound..<firstOfSecond.lowerBound].contains("\u{0C}"), "no page break between the pages")

        let pictures = try await f.exporter.export(itemName: "Letters", pages: pages,
                                                   options: ExportOptions(format: .docx, docxLayout: .pageImages))
        defer { pictures.removeTemporaryFiles() }
        let thumbnail = try Self.quickLook(pictures.files[0])
        // The first page's picture: its printed lines are ink in the top
        // fifth, on white everywhere else.
        let top = Self.inkFraction(thumbnail, rows: 0.04..<0.2), rest = Self.inkFraction(thumbnail, rows: 0.4..<0.95)
        #expect(top > 0.004, "Quick Look drew no page picture (ink \(top))")
        #expect(rest < 0.001, "Quick Look drew ink where the page is blank (\(rest))")
        print(String(format: "WORD | editable: %d lines read back in order, page break read | pictures: Quick Look ink %.2f%% top, %.3f%% below",
                     firstLines.count + secondLines.count, top * 100, rest * 100))
    }

    /// Quick Look's drawing of `file`, 800 points on its long side.
    static func quickLook(_ file: URL) throws -> CGImage {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackQuickLook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        process.arguments = ["-t", "-s", "800", "-o", folder.path, file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        // Read whole now: an image from a file is decoded only when drawn,
        // and the folder is gone by then.
        let png = try Data(contentsOf: folder.appendingPathComponent(file.lastPathComponent + ".png"))
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil), "Quick Look drew nothing for \(file.lastPathComponent)")
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// The share of pixels darker than mid-grey in a band of rows.
    static func inkFraction(_ image: CGImage, rows: Range<Double>) -> Double {
        let width = image.width, height = image.height
        // The context keeps its own buffer: a Swift array passed as `&` is
        // only valid during the call that makes the context.
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self), stride = context.bytesPerRow
        // Row 0 of the buffer is the top of the image.
        let first = Int(rows.lowerBound * Double(height)), last = Int(rows.upperBound * Double(height))
        var dark = 0
        for row in first..<last { for column in 0..<width where pixels[row * stride + column] < 128 { dark += 1 } }
        return Double(dark) / Double(max((last - first) * width, 1))
    }
    #endif
}
