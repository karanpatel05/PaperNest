import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// Page numbers, a header and a footer written on every exported page — as
/// real text, so a Bates number can be searched — and nothing when none is
/// asked for.
@Suite struct PageMarksTests {
    @Test func eachStyleNumbersThePageItsOwnWay() {
        var marks = PageMarks(numbers: .plain)
        #expect(marks.number(forPage: 0, of: 12) == "1")
        marks.numbers = .ofTotal
        #expect(marks.number(forPage: 2, of: 12) == "3 / 12")
        marks.firstNumber = 10
        #expect(marks.number(forPage: 0, of: 3) == "10 / 12", "counted from the first number")
        marks = PageMarks(numbers: .bates, firstNumber: 7, batesPrefix: "ABC", batesDigits: 6)
        #expect(marks.number(forPage: 2, of: 3) == "ABC000009")
        #expect(PageMarks().number(forPage: 0, of: 1) == nil)
    }

    @Test func onlyMarksWithSomethingToWriteAreActive() {
        #expect(!PageMarks().isActive)
        #expect(!PageMarks(header: "   ").isActive)
        #expect(PageMarks(header: "Draft").isActive)
        #expect(PageMarks(footer: "Confidential").isActive)
        #expect(PageMarks(numbers: .plain).isActive)
    }

    @Test func aPDFCarriesTheNumberHeaderAndFooterOnEveryPage() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Alpha page", "Beta page", "Gamma page"])
        var options = ExportOptions(format: .pdf)
        options.pageMarks = PageMarks(numbers: .bates, firstNumber: 1, batesPrefix: "ACME", batesDigits: 5,
                                      header: "Case 24-118", footer: "Privileged")
        let output = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: options)
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        #expect(pdf.pageCount == 3)
        for index in 0..<3 {
            let text = pdf.page(at: index)?.string ?? ""
            #expect(text.contains("ACME0000\(index + 1)"), "page \(index + 1): \(text)")
            #expect(text.contains("Case 24-118") && text.contains("Privileged"), "page \(index + 1): \(text)")
        }
        #expect(pdf.page(at: 1)?.string?.contains("Beta page") == true, "the page's own words are kept")
        // PDFKit reads the spaces around the slash as it likes; the numbers are what matter.
        var ofTotal = ExportOptions(format: .pdf)
        ofTotal.pageMarks = PageMarks(numbers: .ofTotal)
        let counted = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: ofTotal)
        defer { counted.removeTemporaryFiles() }
        let second = (PDFDocument(url: counted.files[0])?.page(at: 1)?.string ?? "").replacingOccurrences(of: " ", with: "")
        #expect(second.contains("2/3"), "page 2: \(second)")
        // A Bates number can be found like any word.
        let hits = pdf.findString("ACME00002", withOptions: [])
        #expect(hits.count == 1 && hits.first?.pages.first == pdf.page(at: 1))
    }

    @Test func theMarksSitInTheMarginsOfThePaper() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Only page"])
        var options = ExportOptions(format: .pdf)
        options.pageMarks = PageMarks(numbers: .plain, numberPosition: .bottomRight, firstNumber: 7,
                                      header: "Top line", footer: "Bottom line")
        let output = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: options)
        defer { output.removeTemporaryFiles() }
        let page = try #require(PDFDocument(url: output.files[0])?.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        func place(of text: String) -> CGRect? {
            guard let string = page.string else { return nil }
            let range = (string as NSString).range(of: text)
            guard range.location != NSNotFound else { return nil }
            return page.selection(for: range)?.bounds(for: page)
        }
        let number = try #require(place(of: "7"))
        #expect(number.minY < 60 && number.maxX > box.width - 80, "the number is in the bottom right: \(number)")
        let header = try #require(place(of: "Top line"))
        #expect(header.maxY > box.height - 60 && abs(header.midX - box.midX) < 40, "the header is centred at the top: \(header)")
        let footer = try #require(place(of: "Bottom line"))
        #expect(footer.minY < 60 && footer.minX < 80, "the footer is in the bottom left: \(footer)")
    }

    @Test func noMarksLeavesAnUntouchedPDFAsItCame() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Only page"])
        let plain = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: ExportOptions(format: .pdf))
        defer { plain.removeTemporaryFiles() }
        let source = try await fixture.store.assetData(try #require({ () -> AssetID? in
            if case .pdfPage(let id, _) = pages[0].content { return id }; return nil
        }())).0
        #expect(try Data(contentsOf: plain.files[0]) == source)
        var options = ExportOptions(format: .pdf)
        options.pageMarks = PageMarks(numbers: .plain)
        let numbered = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: options)
        defer { numbered.removeTemporaryFiles() }
        #expect(try Data(contentsOf: numbered.files[0]) != source, "a numbered page has to be drawn on")
    }

    @Test func aPictureCarriesTheNumberToo() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["Only page"])
        var options = ExportOptions(format: .png, imageDPI: 72)
        options.pageMarks = PageMarks(numbers: .ofTotal, numberPosition: .bottomRight)
        let output = try await fixture.exporter.export(itemName: "Doc", pages: pages, options: options)
        defer { output.removeTemporaryFiles() }
        let source = try #require(CGImageSourceCreateWithURL(output.files[0] as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        // Rows run top first, so the bottom right corner is in the last rows.
        var dark = 0
        for y in 10..<45 { for x in (image.width - 90)..<(image.width - 10) {
            let o = (image.height - 1 - y) * ctx.bytesPerRow + x * 4
            if data[o] < 128 { dark += 1 }
        } }
        #expect(dark > 10, "no number drawn in the corner")
    }
}
