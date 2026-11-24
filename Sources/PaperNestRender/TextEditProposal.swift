import CoreGraphics
import Foundation
import PDFKit
import PaperNestCore
#if canImport(AppKit)
import AppKit
private typealias PlatformFont = NSFont
private typealias PlatformColor = NSColor
#elseif canImport(UIKit)
import UIKit
private typealias PlatformFont = UIFont
private typealias PlatformColor = UIColor
#endif

extension PageRenderer {
    /// The text box that would replace the selected words of `page`: `text`
    /// where the lines in `lineBoxes` are (normalized, one per selected
    /// line), in the PDF's own size, nearest style and ink colour, with a
    /// patch over each line in the colour of the paper around it.
    ///
    /// The font is read from the file where it says; otherwise the size comes
    /// from the line's height and the ink from the darkest pixels in it. The
    /// paper's colour is sampled from a picture of the page as it is shown,
    /// patches already on it included, so a second edit on the same line
    /// matches the first.
    public func textEditProposal(for page: Page, text: String, lineBoxes: [NormalizedRect]) async throws -> TextBox {
        let size = page.sourceSize
        let lines = lineBoxes.map { CGRect(x: $0.x * size.width, y: $0.y * size.height,
                                           width: $0.width * size.width, height: $0.height * size.height) }
            .filter { $0.width > 0 && $0.height > 0 }
        guard let first = lines.first else { throw RenderError.sourceDamaged }

        let read = try await fontAttributes(of: page, at: lineBoxes[0])
        let estimate = TextEdit.fontSize(forLineHeight: first.height)
        // A size the file reports far from what the line measures is a
        // transformed font; the line is the better guide then.
        let fontSize = read.flatMap { $0.size > estimate * 0.5 && $0.size < estimate * 2 ? $0.size : nil } ?? estimate
        let style = read.map { TextEdit.style(fromFontName: $0.name) } ?? (family: .sans, isBold: false, isItalic: false)

        let ppp: CGFloat = 2
        let picture = try await renderImage(page, pixelsPerPoint: ppp)
        let pixels = PagePixels(picture)
        let toPixels = page.geometry.sourceToPage.concatenating(CGAffineTransform(scaleX: ppp, y: ppp))
        var covers: [TextCover] = []
        var fallback: RGBAColor?
        for line in lines {
            let patch = TextEdit.coverRect(forLine: line)
            let ring = pixels?.ring(around: patch.applying(toPixels), width: 3 * ppp) ?? []
            let paper = TextEdit.backgroundColor(fromRing: ring) ?? fallback ?? RGBAColor(red: 1, green: 1, blue: 1)
            fallback = fallback ?? paper
            covers.append(TextCover(rect: patch, color: paper))
        }
        let ink = read?.color ?? pixels?.darkest(in: first.applying(toPixels)) ?? .black
        let lineCount = max(1, text.components(separatedBy: "\n").count)
        return TextBox(frame: TextEdit.frame(forLines: lines, fontSize: fontSize, lineCount: lineCount),
                       text: text, fontSize: fontSize, color: ink, alignment: .leading,
                       fontFamily: style.family, isBold: style.isBold, isItalic: style.isItalic, covers: covers)
    }

    /// The font, size and colour the PDF gives the first characters inside
    /// `box`, or nil for a page that is not a PDF or says nothing there.
    private func fontAttributes(of page: Page, at box: NormalizedRect)
        async throws -> (name: String, size: Double, color: RGBAColor?)? {
        guard case .pdfPage(_, let index) = page.content, let data = try await sourcePDFData(for: page),
              let document = PDFDocument(data: data), let pdfPage = document.page(at: index) else { return nil }
        return PDFKitAnnotationLock.run {
            let crop = pdfPage.bounds(for: .cropBox)
            let upright = PageGeometry.uprightPDFSize(box: crop, rotationDegrees: pdfPage.rotation)
            let sourceToPDF = PageGeometry.pdfToSource(box: crop, rotationDegrees: pdfPage.rotation).inverted()
            let rect = CGRect(x: box.x * upright.width, y: box.y * upright.height,
                              width: box.width * upright.width, height: box.height * upright.height)
                .applying(sourceToPDF)
            guard let attributed = pdfPage.selection(for: rect)?.attributedString, attributed.length > 0 else { return nil }
            // The first letter, not a leading space, says what the line is set in.
            let text = attributed.string as NSString
            var index = 0
            while index < text.length - 1,
                  let scalar = Unicode.Scalar(text.character(at: index)), CharacterSet.whitespaces.contains(scalar) {
                index += 1
            }
            let attributes = attributed.attributes(at: index, effectiveRange: nil)
            guard let font = attributes[.font] as? PlatformFont else { return nil }
            var color: RGBAColor?
            if let platform = attributes[.foregroundColor] as? PlatformColor {
                color = Self.rgba(platform.cgColor)
            }
            return (font.fontName, Double(font.pointSize), color)
        }
    }

    private static func rgba(_ color: CGColor) -> RGBAColor? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 3 else { return nil }
        return RGBAColor(red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]), alpha: 1)
    }
}

/// The pixels of a picture drawn by `PageRenderer.bitmap`: 8-bit sRGB, red,
/// green, blue and one byte unused, rows top first.
private struct PagePixels {
    let data: Data
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let bytesPerPixel: Int

    init?(_ image: CGImage) {
        guard image.bitsPerComponent == 8, image.bitsPerPixel >= 24, let data = image.dataProvider?.data as Data? else {
            return nil
        }
        self.data = data
        width = image.width; height = image.height
        bytesPerRow = image.bytesPerRow; bytesPerPixel = image.bitsPerPixel / 8
    }

    func color(x: Int, y: Int) -> RGBAColor? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let offset = y * bytesPerRow + x * bytesPerPixel
        guard offset + 2 < data.count else { return nil }
        return RGBAColor(red: Double(data[offset]) / 255, green: Double(data[offset + 1]) / 255,
                         blue: Double(data[offset + 2]) / 255)
    }

    /// The pixels in a band `width` wide just outside `rect`.
    func ring(around rect: CGRect, width band: CGFloat) -> [RGBAColor] {
        let outer = rect.insetBy(dx: -band, dy: -band)
        var found: [RGBAColor] = []
        for y in Int(outer.minY.rounded(.down))...Int(outer.maxY.rounded(.up)) {
            for x in Int(outer.minX.rounded(.down))...Int(outer.maxX.rounded(.up)) {
                let point = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                guard !rect.contains(point), let pixel = color(x: x, y: y) else { continue }
                found.append(pixel)
            }
        }
        return found
    }

    /// The darkest pixel inside `rect` — a letter's ink, on a page that does
    /// not say what colour its text is.
    func darkest(in rect: CGRect) -> RGBAColor? {
        var best: (RGBAColor, Double)?
        for y in Int(rect.minY.rounded(.down))...Int(rect.maxY.rounded(.up)) {
            for x in Int(rect.minX.rounded(.down))...Int(rect.maxX.rounded(.up)) {
                guard let pixel = color(x: x, y: y) else { continue }
                let light = pixel.red + pixel.green + pixel.blue
                if best == nil || light < best!.1 { best = (pixel, light) }
            }
        }
        return best?.0
    }
}
