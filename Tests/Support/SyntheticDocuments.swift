import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Generates synthetic fixtures; no real user documents are used in tests,
/// samples or screenshots.
///
/// Every fixture carries an orientation marker: a solid square in the
/// top-left corner of its upright content (black in PDFs, red in images).
/// Rendering tests look for the marker to prove pages come out upright.
public enum SyntheticDocuments {
    public static let markerInset: CGFloat = 20
    public static let markerSize: CGFloat = 60

    /// A text PDF with one page per string, drawn with real text so it stays
    /// selectable and extractable.
    public static func textPDF(pages: [String], size: CGSize = CGSize(width: 612, height: 792)) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let ctx = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle: "Synthetic"] as CFDictionary)!
        for text in pages {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: markerInset, y: size.height - markerInset - markerSize, width: markerSize, height: markerSize))
            drawText(text, in: ctx, at: CGPoint(x: 72, y: size.height - 140), size: 18)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// A PDF that opens only with `password`.
    public static func encryptedPDF(text: String, password: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let info: [CFString: Any] = [kCGPDFContextUserPassword: password, kCGPDFContextOwnerPassword: password + "-owner"]
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, info as CFDictionary)!
        ctx.beginPDFPage(nil)
        drawText(text, in: ctx, at: CGPoint(x: 72, y: 600), size: 18)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    /// A text PDF whose pages carry a `/Rotate` entry.
    public static func rotatedPDF(degrees: Int, text: String = "Rotated page") -> Data {
        let base = textPDF(pages: [text])
        let document = PDFDocument(data: base)!
        document.page(at: 0)!.rotation = degrees
        return document.dataRepresentation()!
    }

    /// An image whose upright content is `width`×`height` pixels with a red
    /// marker top-left. `exifOrientation` 6 stores the pixels rotated a
    /// quarter turn counterclockwise, as a phone held upright does.
    public static func image(width: Int, height: Int, type: UTType, exifOrientation: Int = 1, dpi: Int? = nil,
                             transparentBackground: Bool = false) -> Data {
        let upright = drawUpright(width: width, height: height, transparent: transparentBackground)
        let stored: CGImage
        if exifOrientation == 6 {
            let ctx = bitmapContext(width: height, height: width, transparent: transparentBackground)
            ctx.translateBy(x: CGFloat(height), y: 0)
            ctx.rotate(by: .pi / 2)
            ctx.draw(upright, in: CGRect(x: 0, y: 0, width: width, height: height))
            stored = ctx.makeImage()!
        } else {
            stored = upright
        }
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        var props: [CFString: Any] = [kCGImagePropertyOrientation: exifOrientation]
        if let dpi {
            props[kCGImagePropertyDPIWidth] = dpi
            props[kCGImagePropertyDPIHeight] = dpi
        }
        if type == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = 0.9 }
        CGImageDestinationAddImage(dest, stored, props as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    /// White page carrying `lines` of black text, the first line near the
    /// top. Used to check text recognition against known words and places.
    public static func textImage(lines: [String], width: Int = 1000, height: Int = 1400,
                                 type: UTType = .png, fontSize: CGFloat = 48) -> Data {
        let ctx = bitmapContext(width: width, height: height, transparent: false)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // y-up bitmap: the first baseline sits a tenth from the top.
        drawText(lines.joined(separator: "\n"), in: ctx,
                 at: CGPoint(x: CGFloat(width) / 12, y: CGFloat(height) * 0.9), size: fontSize)
        let image = ctx.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: 1] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    private static func drawUpright(width: Int, height: Int, transparent: Bool) -> CGImage {
        let ctx = bitmapContext(width: width, height: height, transparent: transparent)
        if !transparent {
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let marker = CGFloat(min(width, height)) / 5
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        // Top-left in y-up bitmap coordinates.
        ctx.fill(CGRect(x: 0, y: CGFloat(height) - marker, width: marker, height: marker))
        // Dark ink stroke across the middle, used for transparency checks.
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: CGFloat(height) / 2 - 2, width: CGFloat(width), height: 4))
        return ctx.makeImage()!
    }

    private static func bitmapContext(width: Int, height: Int, transparent: Bool) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: transparent ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
    }

    private static func drawText(_ text: String, in ctx: CGContext, at origin: CGPoint, size: CGFloat) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        var y = origin.y
        for line in text.components(separatedBy: "\n") {
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ])
            let ctLine = CTLineCreateWithAttributedString(attributed)
            ctx.textPosition = CGPoint(x: origin.x, y: y)
            CTLineDraw(ctLine, ctx)
            y -= size * 1.5
        }
    }
}

/// Reads pixels from rendered output for assertions.
public enum PixelProbe {
    public struct RGB: Equatable, CustomStringConvertible {
        public var r, g, b: UInt8
        public init(r: UInt8, g: UInt8, b: UInt8) {
            self.r = r
            self.g = g
            self.b = b
        }
        public var description: String { "rgb(\(r),\(g),\(b))" }
        public var isWhite: Bool { r > 230 && g > 230 && b > 230 }
        public var isRed: Bool { r > 180 && g < 80 && b < 80 }
        public var isDark: Bool { r < 80 && g < 80 && b < 80 }
        public var isGray: Bool { abs(Int(r) - Int(g)) <= 2 && abs(Int(g) - Int(b)) <= 2 }
    }

    /// Pixel at a fractional position (0...1) measured from the top-left.
    public static func pixel(_ image: CGImage, x: Double, y: Double) -> RGB {
        let width = image.width, height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let px = min(width - 1, max(0, Int(Double(width) * x)))
        // Bitmap memory starts at the top row.
        let py = min(height - 1, max(0, Int(Double(height) * y)))
        let i = (py * width + px) * 4
        return RGB(r: buffer[i], g: buffer[i + 1], b: buffer[i + 2])
    }

    /// Distinct gray levels present, for checking black-and-white output.
    public static func grayLevels(_ image: CGImage) -> Set<UInt8> {
        let width = image.width, height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ctx = CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var levels = Set<UInt8>()
        for i in stride(from: 0, to: buffer.count, by: 4) { levels.insert(buffer[i]) }
        return levels
    }

    public static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Renders page `index` of a PDF to a bitmap, honoring `/Rotate`.
    public static func renderPDFPage(_ data: Data, index: Int, scale: CGFloat = 0.5) -> CGImage? {
        guard let document = PDFDocument(data: data), let page = document.page(at: index) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let rotated = page.rotation % 180 != 0
        let size = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        return page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox).cgImageRepresentation
    }
}

#if canImport(AppKit)
import AppKit
extension NSImage {
    var cgImageRepresentation: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
#else
import UIKit
extension UIImage {
    var cgImageRepresentation: CGImage? { cgImage }
}
#endif

extension SyntheticDocuments {
    /// A real form (`acroFormPDF`) whose author switched copying off, the way
    /// a government form arrives: it opens for anyone, can be filled in and
    /// printed, and its contents may not be copied out.
    public static func restrictedAcroFormPDF(fields: [FormFieldSpec] = [FormFieldSpec(name: "customer")]) -> Data {
        let open = acroFormPDF(fields: fields)
        guard let document = PDFDocument(data: open) else { return open }
        let allowed = PDFAccessPermissions.allowsLowQualityPrinting.rawValue
            | PDFAccessPermissions.allowsHighQualityPrinting.rawValue
            | PDFAccessPermissions.allowsFormFieldEntry.rawValue
            | PDFAccessPermissions.allowsContentAccessibility.rawValue
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("restricted-form-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        guard document.write(to: url, withOptions: [.ownerPasswordOption: "owner-only",
                                                    .accessPermissionsOption: NSNumber(value: allowed)]),
              let written = try? Data(contentsOf: url) else { return open }
        return written
    }

    /// A PDF whose author limited what may be done with it, the way a
    /// government form is: an owner password nobody is given, and copying or
    /// printing switched off. Without `userPassword` it opens for anyone.
    ///
    /// Each string is a page, drawn like `textPDF`'s; an empty string is a
    /// blank page. The default is one blank page with copying off.
    public static func restrictedPDF(pages: [String] = [""], allowsCopying: Bool = false,
                                     allowsPrinting: Bool = true, userPassword: String? = nil) -> Data {
        let data = NSMutableData()
        let size = CGSize(width: 612, height: 792)
        var box = CGRect(origin: .zero, size: size)
        var info: [CFString: Any] = [kCGPDFContextOwnerPassword: "owner-only",
                                     kCGPDFContextAllowsCopying: allowsCopying,
                                     kCGPDFContextAllowsPrinting: allowsPrinting]
        if let userPassword { info[kCGPDFContextUserPassword] = userPassword }
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, info as CFDictionary)!
        for text in pages {
            ctx.beginPDFPage(nil)
            if !text.isEmpty {
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                ctx.fill(CGRect(x: markerInset, y: size.height - markerInset - markerSize, width: markerSize, height: markerSize))
                drawText(text, in: ctx, at: CGPoint(x: 72, y: size.height - 140), size: 18)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}

extension SyntheticDocuments {
    /// A PDF whose pages carry only raster content, the way a scan of paper
    /// arrives: there is no text layer to extract. Used to check that text
    /// indexing can tell "looked, found nothing" apart from "not looked at".
    /// `raster` is the bitmap the page is a photograph of. The default is small
    /// and nearly flat, which is enough to stand for "a PDF whose marks are an
    /// image". Pass a large, detailed one when the test is about *size* — a
    /// 400×560 near-flat PNG is already more compact than any re-encode of it,
    /// so it cannot show compression working.
    /// One field of a hand-built form.
    public struct FormFieldSpec: Sendable {
        /// `/FT` — `Tx` for text, `Btn` for a checkbox (or, with the radio
        /// flag 32768 in `flags`, a radio group), `Ch` for a choice.
        public var type: String
        public var name: String
        public var value: String
        public var flags: Int
        public var widgetCount: Int
        /// A choice's `/Opt` (default `One`, `Two`), or a radio group's
        /// buttons: one widget per name, its on-state.
        public var options: [String]?
        /// Written as the choice's `/Opt` as is, for shapes `options` cannot
        /// say (export and display pairs).
        public var rawOptions: String?
        /// A radio group's own `/Opt`, written as is.
        public var radioOpt: String?
        /// The field's formatting script (`/AA /F`, JavaScript), as Acrobat
        /// writes one for a date field: `AFDate_FormatEx("mm/dd/yyyy");`.
        public var script: String?
        /// Written as a stream object rather than a string, as many forms do.
        public var scriptInStream: Bool

        public init(type: String = "Tx", name: String, value: String = "", flags: Int = 0,
                    widgetCount: Int = 1, options: [String]? = nil, rawOptions: String? = nil, radioOpt: String? = nil,
                    script: String? = nil, scriptInStream: Bool = false) {
            self.type = type
            self.name = name
            self.value = value
            self.flags = flags
            self.widgetCount = widgetCount
            self.options = options
            self.rawOptions = rawOptions
            self.radioOpt = radioOpt
            self.script = script
            self.scriptInStream = scriptInStream
        }

        var isRadio: Bool { type == "Btn" && flags & 32768 != 0 }
    }

    /// A PDF text string: a literal when ASCII, else UTF-16BE with its mark.
    static func pdfText(_ text: String) -> String {
        if text.allSatisfy({ $0.isASCII }) { return "(\(text))" }
        return "<FEFF" + text.utf16.map { String(format: "%04X", $0) }.joined() + ">"
    }

    /// A PDF name: bytes outside plain ASCII letters and digits as `#xx` of UTF-8.
    static func pdfName(_ text: String) -> String {
        "/" + text.utf8.map { byte in
            let c = Character(UnicodeScalar(byte))
            return byte < 0x80 && (c.isLetter || c.isNumber) ? String(c) : String(format: "#%02X", byte)
        }.joined()
    }

    /// A PDF with a **real** document-level `/AcroForm`.
    ///
    /// Written as raw bytes with computed xref offsets because PDFKit cannot
    /// create a form: it keeps one it is given, but never makes one. Without
    /// this there is no honest way to test form filling at all — a widget
    /// annotation on its own is not a form, and PDFKit reports a `fieldName`
    /// for one either way, which misled this project once.
    public static func acroFormPDF(fields: [FormFieldSpec] = [FormFieldSpec(name: "customer")],
                                   cyclicFieldTree: Bool = false, parentName: String? = nil) -> Data {
        let content = Data("BT /Helv 14 Tf 72 700 Td (Agreement) Tj ET\n".utf8)
        // Objects 1...5 are fixed. Multiple widgets share a parent field,
        // with type, value and flags inherited through /Parent. A radio group
        // has a widget per option. With `parentName`, every field sits under
        // one more field of that name, which has no value of its own.
        var nextObject = 6
        let parentID: Int? = parentName == nil ? nil : nextObject
        if parentID != nil { nextObject += 1 }
        var fieldIDs: [Int] = []
        var widgetIDs: [[Int]] = []
        for field in fields {
            fieldIDs.append(nextObject)
            nextObject += 1
            let count = field.isRadio ? (field.options ?? []).count : field.widgetCount
            if count > 1 || field.isRadio {
                widgetIDs.append(Array(nextObject..<(nextObject + count)))
                nextObject += count
            } else { widgetIDs.append([nextObject - 1]) }
        }
        // The radio buttons' looks: a filled square when on, nothing when off.
        let onLook = nextObject, offLook = nextObject + 1
        // Scripts kept as streams come after the looks.
        var scriptIDs: [Int: Int] = [:]
        var nextScript = nextObject + (fields.contains(where: \.isRadio) ? 2 : 0)
        for (index, field) in fields.enumerated() where field.script != nil && field.scriptInStream {
            scriptIDs[index] = nextScript
            nextScript += 1
        }
        let fieldRefs = (parentID.map { [$0] } ?? fieldIDs).map { "\($0) 0 R" }.joined(separator: " ")
        let annotationRefs = widgetIDs.flatMap { $0 }.map { "\($0) 0 R" }.joined(separator: " ")
        var objects: [String] = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [\(fieldRefs)] /DA (/Helv 0 Tf 0 g) >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 0 R >> >> "
                + "/Annots [\(annotationRefs)] /Contents 4 0 R >>",
            "<< /Length \(content.count) >>\nstream\n" + String(decoding: content, as: UTF8.self) + "endstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        ]
        if let parentName {
            objects.append("<< /T \(pdfText(parentName)) /Kids [\(fieldIDs.map { "\($0) 0 R" }.joined(separator: " "))] >>")
        }
        let parentRef = parentID.map { " /Parent \($0) 0 R" } ?? ""
        for (index, field) in fields.enumerated() {
            let top = 630 - index * 40
            if field.isRadio {
                let names = field.options ?? []
                let value = field.value.isEmpty ? "" : " /V \(pdfName(field.value))"
                let children = widgetIDs[index].map { "\($0) 0 R" }.joined(separator: " ")
                objects.append("<< /FT /Btn /T \(pdfText(field.name))\(value) /Ff \(field.flags)\(parentRef)"
                    + (field.radioOpt.map { " /Opt \($0)" } ?? "") + " /Kids [\(children)] >>")
                for (widget, name) in names.enumerated() {
                    let left = 72 + widget * 100
                    let state = name == field.value ? pdfName(name) : "/Off"
                    objects.append("<< /Type /Annot /Subtype /Widget /Parent \(fieldIDs[index]) 0 R /AS \(state) "
                        + "/AP << /N << \(pdfName(name)) \(onLook) 0 R /Off \(offLook) 0 R >> >> "
                        + "/MK << /CA (l) >> /Rect [\(left) \(top - 20) \(left + 20) \(top)] /P 3 0 R /F 4 >>")
                }
                continue
            }
            let options = field.rawOptions ?? (field.options ?? ["One", "Two"]).map(pdfText).joined(separator: " ")
            let script: String = if let text = field.script {
                " /AA << /F << /S /JavaScript /JS " + (scriptIDs[index].map { "\($0) 0 R" } ?? "(" + text
                    .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(")
                    .replacingOccurrences(of: ")", with: "\\)") + ")") + " >> >>"
            } else { "" }
            let attributes = "/FT /\(field.type) /T \(pdfText(field.name)) /V \(pdfText(field.value)) /Ff \(field.flags) /DA (/Helv 12 Tf 0 g)"
                + (field.type == "Ch" ? " /Opt [\(options)]" : "") + script
                + (cyclicFieldTree && index == 0 ? " /Kids [\(fieldIDs[index]) 0 R]" : "")
                + parentRef
            if field.widgetCount > 1 {
                let children = widgetIDs[index].map { "\($0) 0 R" }.joined(separator: " ")
                objects.append("<< \(attributes) /Kids [\(children)] >>")
                for widget in 0..<field.widgetCount {
                    let left = 72 + widget * 120
                    objects.append("<< /Type /Annot /Subtype /Widget /Parent \(fieldIDs[index]) 0 R "
                        + "/Rect [\(left) \(top - 30) \(left + 100) \(top)] /P 3 0 R /F 4 >>")
                }
            } else {
                objects.append("<< /Type /Annot /Subtype /Widget \(attributes) "
                    + "/Rect [72 \(top - 30) 300 \(top)] /P 3 0 R /F 4 >>")
            }
        }
        if fields.contains(where: \.isRadio) {
            let square = "0 0 0 rg 4 4 12 12 re f"
            objects.append("<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length \(square.utf8.count) >>\nstream\n\(square)\nendstream")
            objects.append("<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length 0 >>\nstream\n\nendstream")
        }
        for (index, field) in fields.enumerated() where scriptIDs[index] != nil {
            let text = field.script ?? ""
            objects.append("<< /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream")
        }

        var out = Data("%PDF-1.7\n".utf8)
        out.append(contentsOf: [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A])
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(out.count)
            out.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let xrefAt = out.count
        out.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets {
            out.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
        }
        out.append(Data("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xrefAt)\n%%EOF\n".utf8))
        return out
    }

    /// A PDF carrying the table of contents its author wrote.
    ///
    /// `entries` are `(title, pageIndex, children)`: a child becomes a nested
    /// outline entry under its parent, so depth can be checked rather than
    /// assumed. Verified to survive serialization — labels and page indices
    /// come back intact after a write and reopen.
    public static func outlinedPDF(pages: [String],
                                   entries: [(String, Int, [(String, Int)])]) -> Data {
        let document = PDFDocument(data: textPDF(pages: pages))!
        let root = PDFOutline()
        for (index, entry) in entries.enumerated() {
            let node = PDFOutline()
            node.label = entry.0
            if let page = document.page(at: entry.1) {
                node.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: 792))
            }
            root.insertChild(node, at: index)
            for (childIndex, child) in entry.2.enumerated() {
                let leaf = PDFOutline()
                leaf.label = child.0
                if let page = document.page(at: child.1) {
                    leaf.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: 792))
                }
                node.insertChild(leaf, at: childIndex)
            }
        }
        document.outlineRoot = root
        return document.dataRepresentation()!
    }

    /// A 16×16 lossless WebP: the top-left quadrant red, the rest white.
    ///
    /// A literal rather than drawn, because it cannot be drawn: ImageIO lists
    /// no WebP type among the ones it can *write*, so there is no way to
    /// encode one on this platform. The colours are the point — they let a
    /// test prove the file is really decoded rather than merely accepted.
    public static func webPImage() -> Data {
        Data(base64Encoded: "UklGRioAAABXRUJQVlA4TB4AAAAvD8ADAA/wiv93/7/if/7jAWLBJH/pzilE9H8CThw=")!
    }

    public static func scannedPDF(pages: Int = 1, size: CGSize = CGSize(width: 612, height: 792),
                                  raster: Data? = nil) -> Data {
        let bitmap = PixelProbe.decode(raster ?? image(width: 400, height: 560, type: .png))!
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let ctx = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle: "Synthetic scan"] as CFDictionary)!
        for _ in 0..<pages {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: markerInset, y: size.height - markerInset - markerSize, width: markerSize, height: markerSize))
            ctx.draw(bitmap, in: CGRect(x: 72, y: 100, width: size.width - 144, height: size.height - 240))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}

extension SyntheticDocuments {
    /// A three-page PDF **written out by hand**, whose first page carries a
    /// link to its third page and a link to the web.
    ///
    /// By hand rather than through PDFKit, because a link test has to be a
    /// test of *reading*: on iOS 27.1 a destination set with PDFKit and
    /// written with `dataRepresentation()` came back with no page at all, so
    /// a fixture made that way failed before PaperTack had read a byte. These
    /// are the same bytes on every platform, with nothing opaque in them.
    ///
    /// Page 1 says "One", and so on, in 18-point Helvetica at (72, 652). The
    /// internal link is at x 72…232, y 500…530 and the web link at y 400…430,
    /// both measured from the bottom-left of a 612 × 792 page, as PDF does.
    public static func handBuiltLinkedPDF(linkURL: String = "https://example.com/invoice") -> Data {
        let page = "/Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 9 0 R >> >>"
        func content(_ word: String) -> String {
            let stream = "BT /F1 18 Tf 72 652 Td (\(word)) Tj ET"
            return "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream"
        }
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>",
            "<< \(page) /Contents 6 0 R /Annots [10 0 R 11 0 R] >>",
            "<< \(page) /Contents 7 0 R >>",
            "<< \(page) /Contents 8 0 R >>",
            content("One"), content("Two"), content("Three"),
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Type /Annot /Subtype /Link /Rect [72 500 232 530] /Border [0 0 0] /Dest [5 0 R /XYZ 0 792 null] >>",
            "<< /Type /Annot /Subtype /Link /Rect [72 400 232 430] /Border [0 0 0] "
                + "/A << /S /URI /URI (\(linkURL)) >> >>",
        ]
        var file = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(file.utf8.count)
            file += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let table = file.utf8.count
        file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            let digits = String(offset)
            file += String(repeating: "0", count: 10 - digits.count) + digits + " 00000 n \n"
        }
        file += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        return Data(file.utf8)
    }
}

extension SyntheticDocuments {
    /// A PDF carrying the things a redraw silently loses: a link and a text
    /// form field. Used to check that an unedited page is copied rather than
    /// reproduced as marks on a blank page.
    public static func annotatedPDF(linkURL: URL = URL(string: "https://example.com/invoice")!,
                                    fieldName: String = "customer") -> Data {
        let document = PDFDocument(data: textPDF(pages: ["Signed agreement"]))!
        let page = document.page(at: 0)!

        let link = PDFAnnotation(bounds: CGRect(x: 72, y: 600, width: 140, height: 22),
                                 forType: .link, withProperties: nil)
        link.url = linkURL
        page.addAnnotation(link)

        let field = PDFAnnotation(bounds: CGRect(x: 72, y: 540, width: 160, height: 24),
                                  forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = fieldName
        page.addAnnotation(field)

        return document.dataRepresentation()!
    }

    /// Silent audio as a **hand-built RIFF/WAVE file**, optionally carrying its
    /// own title and artist in a `LIST`/`INFO` chunk.
    ///
    /// Hand-built rather than generated or checked in as a blob for two
    /// reasons: the length is then exactly known — 1.5 seconds reads back as
    /// 1.500 — and there is no opaque binary in the repository to wonder about.
    ///
    /// Only `INAM` (title) and `IART` (artist) are written, because those are
    /// the only two AVFoundation was measured to surface: `IPRD` for an album
    /// is dropped on the floor, and nothing here can carry artwork.
    public static func wavAudio(seconds: Double = 1.5,
                                sampleRate: Int = 8_000,
                                title: String? = nil,
                                artist: String? = nil) -> Data {
        func littleEndian32(_ value: Int) -> Data {
            var bits = UInt32(value).littleEndian
            return withUnsafeBytes(of: &bits) { Data($0) }
        }
        func littleEndian16(_ value: Int) -> Data {
            var bits = UInt16(value).littleEndian
            return withUnsafeBytes(of: &bits) { Data($0) }
        }
        /// RIFF chunks are padded to an even length.
        func chunk(_ identifier: String, _ body: Data) -> Data {
            var out = Data(identifier.utf8) + littleEndian32(body.count) + body
            if body.count % 2 == 1 { out.append(0) }
            return out
        }

        var format = Data()
        format += littleEndian16(1)                  // PCM
        format += littleEndian16(1)                  // mono
        format += littleEndian32(sampleRate)
        format += littleEndian32(sampleRate * 2)     // bytes per second
        format += littleEndian16(2)                  // bytes per frame
        format += littleEndian16(16)                 // bits per sample

        var body = Data("WAVE".utf8)
        body += chunk("fmt ", format)
        let tags = [("INAM", title), ("IART", artist)].compactMap { key, value in
            value.map { (key, $0) }
        }
        if !tags.isEmpty {
            var info = Data("INFO".utf8)
            for (key, value) in tags {
                info += chunk(key, Data((value + "\u{0}").utf8))
            }
            body += chunk("LIST", info)
        }
        // Silence: the samples are all zero, so only the count matters.
        body += chunk("data", Data(count: Int(Double(sampleRate) * seconds) * 2))
        return chunk("RIFF", body)
    }

    /// A few frames of generated video, as a QuickTime movie.
    ///
    /// Written by the system's own encoder, because no hand-written bytes make
    /// a real video track — and without a real one there is no honest way to
    /// test that a file reports having a picture. Still synthetic: the frames
    /// are flat grey, and this is nobody's recording. About 1.3 KB.
    public static func videoClip(frames: Int = 6, framesPerSecond: Int32 = 10) async throws -> Data {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyntheticVideo-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
                                                           sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FixtureError.couldNotWrite }
        writer.startSession(atSourceTime: .zero)

        for frame in 0..<frames {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferCGImageCompatibilityKey: true] as CFDictionary, &buffer)
            guard let buffer else { throw FixtureError.couldNotWrite }
            CVPixelBufferLockBaseAddress(buffer, [])
            // A different flat grey per frame, so the frames are not identical.
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(40 + frame * 20),
                   CVPixelBufferGetBytesPerRow(buffer) * 64)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame),
                                                                timescale: framesPerSecond))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return try Data(contentsOf: url)
    }

    /// Silent audio as an M4A, carrying whichever tags are given.
    ///
    /// M4A rather than WAVE because a RIFF file cannot hold these: AVFoundation
    /// drops a WAV `IPRD` album chunk entirely, and there is no standard place
    /// in one for a picture. Made by transcoding `wavAudio` with an
    /// `AVAssetReader` into an `AVAssetWriter`, **not** with
    /// `AVAssetExportSession`, whose `exportAsynchronously` is deprecated in
    /// macOS 15 while this package still supports 14 — it would cost warnings.
    public static func taggedAudio(seconds: Double = 1.0,
                                   title: String? = nil,
                                   artist: String? = nil,
                                   album: String? = nil,
                                   artwork: Data? = nil) async throws -> Data {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyntheticAudio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.wav")
        let destination = directory.appendingPathComponent("tagged.m4a")
        // 44.1 kHz, which the AAC encoder is asked to write.
        try wavAudio(seconds: seconds, sampleRate: 44_100).write(to: source)

        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw FixtureError.couldNotWrite
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        input.expectsMediaDataInRealTime = false
        writer.metadata = [
            tag(.commonIdentifierTitle, title.map { $0 as NSString }, kCMMetadataBaseDataType_UTF8),
            tag(.commonIdentifierArtist, artist.map { $0 as NSString }, kCMMetadataBaseDataType_UTF8),
            tag(.commonIdentifierAlbumName, album.map { $0 as NSString }, kCMMetadataBaseDataType_UTF8),
            tag(.commonIdentifierArtwork, artwork.map { $0 as NSData }, kCMMetadataBaseDataType_PNG),
        ].compactMap { $0 }
        writer.add(input)

        guard reader.startReading(), writer.startWriting() else {
            throw writer.error ?? reader.error ?? FixtureError.couldNotWrite
        }
        writer.startSession(atSourceTime: .zero)
        while let buffer = output.copyNextSampleBuffer() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            if !input.append(buffer) { break }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        if reader.status == .failed, let error = reader.error { throw error }
        return try Data(contentsOf: destination)
    }

    private static func tag(_ identifier: AVMetadataIdentifier,
                            _ value: (any NSCopying & NSObjectProtocol)?,
                            _ dataType: CFString) -> AVMetadataItem? {
        guard let value else { return nil }
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value
        item.dataType = dataType as String
        return item
    }

    public enum FixtureError: Error { case couldNotWrite }
}

extension SyntheticDocuments {
    /// Where `markedUpPDF` puts its marks, in PDF user space (y up, on a
    /// 612 × 792 media box).
    public enum MarkedUp {
        /// A red square, shown and printed.
        public static let shownAndPrinted = CGRect(x: 100, y: 560, width: 80, height: 80)
        /// A blue square that is shown but not printed: its print flag is off.
        public static let shownOnly = CGRect(x: 300, y: 560, width: 80, height: 80)
        /// A green square whose author hid it.
        public static let hidden = CGRect(x: 100, y: 360, width: 80, height: 80)
        /// A link, which is not a mark.
        public static let link = CGRect(x: 300, y: 360, width: 80, height: 80)
    }

    /// A page whose only marks are **annotations**, the way a PDF arrives from
    /// another app that drew boxes or stamps on it. The page's own content is
    /// blank, so whatever shows came from an annotation. `MarkedUp` says where
    /// each one is.
    ///
    /// `rotation` is the page's `/Rotate`; `cropBox` sets a crop box inside
    /// the media box, as a scanner or Acrobat's crop tool leaves one.
    public static func markedUpPDF(rotation: Int = 0, cropBox: CGRect? = nil) -> Data {
        let blank = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: blank as CFMutableData)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()
        let document = PDFDocument(data: blank as Data)!
        let page = document.page(at: 0)!
        if let cropBox { page.setBounds(cropBox, for: .cropBox) }
        page.rotation = rotation

        func square(_ bounds: CGRect, red: CGFloat, green: CGFloat, blue: CGFloat) -> PDFAnnotation {
            let annotation = PDFAnnotation(bounds: bounds, forType: .square, withProperties: nil)
            #if canImport(AppKit)
            let color = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
            #else
            let color = UIColor(red: red, green: green, blue: blue, alpha: 1)
            #endif
            annotation.color = color
            annotation.interiorColor = color
            return annotation
        }
        page.addAnnotation(square(MarkedUp.shownAndPrinted, red: 1, green: 0, blue: 0))
        let shownOnly = square(MarkedUp.shownOnly, red: 0, green: 0, blue: 1)
        shownOnly.shouldPrint = false
        page.addAnnotation(shownOnly)
        let hidden = square(MarkedUp.hidden, red: 0, green: 0.8, blue: 0)
        hidden.shouldDisplay = false
        page.addAnnotation(hidden)
        let link = PDFAnnotation(bounds: MarkedUp.link, forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.com/terms")
        page.addAnnotation(link)
        return document.dataRepresentation()!
    }
}

/// A sticky note for `SyntheticDocuments.notesPDF`, in the page's PDF space
/// (points, y up).
public struct SyntheticNote: Sendable {
    public var contents: String
    public var rect: CGRect
    public var author: String?
    /// The index, among the same page's notes, of the note this replies to.
    public var replyTo: Int?
    public var hidden: Bool
    /// A review status ("Accepted") rather than a comment.
    public var state: String?
    /// When it was last changed, as the file writes it (`/M`, "D:2026…").
    public var modified: String?

    public init(_ contents: String, rect: CGRect, author: String? = nil, replyTo: Int? = nil,
                hidden: Bool = false, state: String? = nil, modified: String? = nil) {
        self.contents = contents
        self.rect = rect
        self.author = author
        self.replyTo = replyTo
        self.hidden = hidden
        self.state = state
        self.modified = modified
    }
}

extension SyntheticDocuments {
    /// A PDF whose pages carry sticky notes, written byte by byte so every
    /// key is exactly what a test asks for — replies (`/IRT`) included, which
    /// PDFKit does not write. Each page has a line of real text and the
    /// orientation marker; `freeText` adds a typed text box, a mark that is
    /// not a note.
    public static func notesPDF(pages: [(text: String, notes: [SyntheticNote], freeText: String?)],
                                size: CGSize = CGSize(width: 612, height: 792), rotation: Int = 0) -> Data {
        var objects: [String] = []   // body of object n is objects[n - 1]
        func add(_ body: String) -> Int { objects.append(body); return objects.count }
        func hex(_ text: String) -> String {
            "<FEFF" + text.utf16.map { String(format: "%04X", $0) }.joined() + ">"
        }
        func number(_ value: CGFloat) -> String { String(format: "%.2f", Double(value)) }
        func rect(_ r: CGRect) -> String { "[\(number(r.minX)) \(number(r.minY)) \(number(r.maxX)) \(number(r.maxY))]" }

        let catalog = add("")            // filled in once the pages object is known
        let pagesObject = add("")
        let font = add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        var kids: [Int] = []
        for page in pages {
            let marker = "0 0 0 rg \(number(markerInset)) \(number(size.height - markerInset - markerSize)) \(number(markerSize)) \(number(markerSize)) re f"
            let escaped = page.text.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)")
            let stream = "\(marker)\nBT /F1 18 Tf 72 \(number(size.height - 160)) Td (\(escaped)) Tj ET"
            let content = add("<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream")
            // Notes first, so replies can name the object they answer.
            var noteObjects: [Int] = []
            for _ in page.notes { noteObjects.append(add("")) }
            for (index, note) in page.notes.enumerated() {
                // An appearance of its own, as Preview and Acrobat write one: a
                // solid yellow square, so a reader that draws notes draws this.
                let square = "1 0.8 0 rg 0 0 \(number(note.rect.width)) \(number(note.rect.height)) re f"
                let appearance = add("<< /Type /XObject /Subtype /Form /BBox [0 0 \(number(note.rect.width)) \(number(note.rect.height))] /Length \(square.utf8.count) >>\nstream\n\(square)\nendstream")
                var body = "<< /Type /Annot /Subtype /Text /Rect \(rect(note.rect)) /Contents \(hex(note.contents)) /Name /Comment /AP << /N \(appearance) 0 R >>"
                if let author = note.author { body += " /T \(hex(author))" }
                if note.hidden { body += " /F 2" } else { body += " /F 4" }
                if let reply = note.replyTo { body += " /IRT \(noteObjects[reply]) 0 R" }
                if let state = note.state { body += " /State (\(state)) /StateModel (Review)" }
                if let modified = note.modified { body += " /M (\(modified))" }
                body += " >>"
                objects[noteObjects[index] - 1] = body
            }
            var annots = noteObjects
            if let freeText = page.freeText {
                annots.append(add("<< /Type /Annot /Subtype /FreeText /Rect [72 300 300 340] /Contents \(hex(freeText)) /DA (/Helv 12 Tf 0 g) /F 4 >>"))
            }
            let annotList = annots.isEmpty ? "" : " /Annots [\(annots.map { "\($0) 0 R" }.joined(separator: " "))]"
            kids.append(add("""
                << /Type /Page /Parent \(pagesObject) 0 R /MediaBox [0 0 \(number(size.width)) \(number(size.height))] \
                /Rotate \(rotation) /Resources << /Font << /F1 \(font) 0 R >> >> /Contents \(content) 0 R\(annotList) >>
                """))
        }
        objects[catalog - 1] = "<< /Type /Catalog /Pages \(pagesObject) 0 R >>"
        objects[pagesObject - 1] = "<< /Type /Pages /Kids [\(kids.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(kids.count) >>"

        var output = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(output.utf8.count)
            output += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xref = output.utf8.count
        output += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { output += String(format: "%010d 00000 n \n", offset) }
        output += "trailer\n<< /Size \(objects.count + 1) /Root \(catalog) 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(output.utf8)
    }
}

/// A file for `SyntheticDocuments.attachmentsPDF` to carry.
public struct SyntheticAttachment: Sendable {
    public var contents: Data
    /// `/F`, in the PDF's own encoding (ASCII here).
    public var name: String?
    /// `/UF`, written as UTF-16: the name a reader shows first.
    public var unicodeName: String?
    public var description: String?
    /// Its type, written as PDFs write it: "text/csv" becomes `/text#2Fcsv`.
    public var mimeType: String?
    /// `/Params /Size`: the file's word for its size, which may be a lie.
    public var declaredSize: Int?
    /// `/Params /ModDate`, as the file writes it ("D:2026…").
    public var modified: String?
    /// Stored Flate-compressed, as most writers store attachments.
    public var compressed: Bool
    /// Only names a file elsewhere: no `/EF`, nothing to open.
    public var external: Bool
    /// The page (from 0) it is pinned to as a file attachment; nil for one
    /// of the PDF's own embedded files.
    public var page: Int?

    public init(_ contents: Data, name: String? = nil, unicodeName: String? = nil, description: String? = nil,
                mimeType: String? = nil, declaredSize: Int? = nil, modified: String? = nil, compressed: Bool = false,
                external: Bool = false, page: Int? = nil) {
        self.contents = contents
        self.name = name
        self.unicodeName = unicodeName
        self.description = description
        self.mimeType = mimeType
        self.declaredSize = declaredSize ?? contents.count
        self.modified = modified
        self.compressed = compressed
        self.external = external
        self.page = page
    }
}

extension SyntheticDocuments {
    /// A PDF carrying files, written byte by byte, since PDFKit writes none
    /// and drops any it is given. The PDF's own embedded files go in its
    /// `/EmbeddedFiles` name tree (split across two `/Kids` with
    /// `splitIntoKids`); the rest are file attachments on their pages. Each
    /// page has a line of real text.
    public static func attachmentsPDF(pages: [String], attachments: [SyntheticAttachment],
                                      splitIntoKids: Bool = false) -> Data {
        var objects: [Data] = []   // body of object n is objects[n - 1]
        func add(_ body: String) -> Int { objects.append(Data(body.utf8)); return objects.count }
        func add(_ body: Data) -> Int { objects.append(body); return objects.count }
        func hex(_ text: String) -> String { "<FEFF" + text.utf16.map { String(format: "%04X", $0) }.joined() + ">" }
        func literal(_ text: String) -> String {
            "(" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(")
                .replacingOccurrences(of: ")", with: "\\)") + ")"
        }
        /// zlib's format, which `/FlateDecode` reads: a header, the deflated
        /// bytes, and their Adler-32 checksum.
        func flate(_ data: Data) -> Data {
            let raw = (try? (data as NSData).compressed(using: .zlib) as Data) ?? Data()
            var a: UInt32 = 1, b: UInt32 = 0
            for byte in data { a = (a + UInt32(byte)) % 65_521; b = (b + a) % 65_521 }
            var out = Data([0x78, 0x9C])
            out.append(raw)
            out.append(contentsOf: withUnsafeBytes(of: ((b << 16) | a).bigEndian, Array.init))
            return out
        }

        let catalog = add("")
        let pagesObject = add("")
        let font = add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        var specs: [(object: Int, attachment: SyntheticAttachment, key: String)] = []
        for (index, attachment) in attachments.enumerated() {
            var body = "<< /Type /Filespec"
            if let name = attachment.name { body += " /F \(literal(name))" }
            if let name = attachment.unicodeName { body += " /UF \(hex(name))" }
            if let description = attachment.description { body += " /Desc \(hex(description))" }
            if !attachment.external {
                let stored = attachment.compressed ? flate(attachment.contents) : attachment.contents
                var head = "<< /Type /EmbeddedFile /Length \(stored.count)"
                if attachment.compressed { head += " /Filter /FlateDecode" }
                if let type = attachment.mimeType { head += " /Subtype /" + type.replacingOccurrences(of: "/", with: "#2F") }
                var parameters: [String] = []
                if let size = attachment.declaredSize { parameters.append("/Size \(size)") }
                if let modified = attachment.modified { parameters.append("/ModDate (\(modified))") }
                if !parameters.isEmpty { head += " /Params << \(parameters.joined(separator: " ")) >>" }
                var stream = Data((head + " >>\nstream\n").utf8)
                stream.append(stored)
                stream.append(Data("\nendstream".utf8))
                let file = add(stream)
                body += " /EF << /F \(file) 0 R >>"
            }
            body += " >>"
            specs.append((add(body), attachment, String(format: "%03d", index)))
        }

        var kids: [Int] = []
        for (pageIndex, text) in pages.enumerated() {
            let stream = "BT /F1 18 Tf 72 600 Td \(literal(text)) Tj ET"
            let content = add("<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream")
            var annots: [Int] = []
            for spec in specs where spec.attachment.page == pageIndex {
                var body = "<< /Type /Annot /Subtype /FileAttachment /Rect [100 650 120 670] /FS \(spec.object) 0 R /Name /PushPin"
                if let description = spec.attachment.description { body += " /Contents \(hex(description))" }
                annots.append(add(body + " >>"))
            }
            let annotList = annots.isEmpty ? "" : " /Annots [\(annots.map { "\($0) 0 R" }.joined(separator: " "))]"
            kids.append(add("<< /Type /Page /Parent \(pagesObject) 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 \(font) 0 R >> >> /Contents \(content) 0 R\(annotList) >>"))
        }

        let own = specs.filter { $0.attachment.page == nil }
        func pairs(_ list: ArraySlice<(object: Int, attachment: SyntheticAttachment, key: String)>) -> String {
            list.map { "\(literal($0.key)) \($0.object) 0 R" }.joined(separator: " ")
        }
        var catalogBody = "<< /Type /Catalog /Pages \(pagesObject) 0 R"
        if !own.isEmpty {
            let tree: Int
            if splitIntoKids && own.count > 1 {
                let half = own.count / 2
                let first = own[..<half], second = own[half...]
                let a = add("<< /Names [\(pairs(first))] /Limits [\(literal(first.first!.key)) \(literal(first.last!.key))] >>")
                let b = add("<< /Names [\(pairs(second))] /Limits [\(literal(second.first!.key)) \(literal(second.last!.key))] >>")
                tree = add("<< /Kids [\(a) 0 R \(b) 0 R] >>")
            } else {
                tree = add("<< /Names [\(pairs(own[...]))] >>")
            }
            catalogBody += " /Names << /EmbeddedFiles \(tree) 0 R >>"
        }
        objects[catalog - 1] = Data((catalogBody + " >>").utf8)
        objects[pagesObject - 1] = Data("<< /Type /Pages /Kids [\(kids.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(kids.count) >>".utf8)

        var output = Data("%PDF-1.7\n".utf8)
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(output.count)
            output.append(Data("\(index + 1) 0 obj\n".utf8))
            output.append(body)
            output.append(Data("\nendobj\n".utf8))
        }
        let xref = output.count
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { table += String(format: "%010d 00000 n \n", offset) }
        table += "trailer\n<< /Size \(objects.count + 1) /Root \(catalog) 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        output.append(Data(table.utf8))
        return output
    }
}

extension SyntheticDocuments {
    /// A form printed flat, with no form of its own, as most paper forms
    /// scanned or saved to PDF are. Page 1 has blanks: "Full name:" and
    /// "Email" before drawn lines, "Date:" before underscores typed as text,
    /// and two empty squares labelled "Yes" and "No". Page 2 has none, only
    /// what documents draw for themselves: an underlined heading, a divider
    /// across the page and a ruled table with words in every row.
    public static func flatFormPDF() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        func rule(_ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat) {
            ctx.setLineWidth(0.75)
            ctx.move(to: CGPoint(x: x0, y: y))
            ctx.addLine(to: CGPoint(x: x1, y: y))
            ctx.strokePath()
        }
        ctx.beginPDFPage(nil)
        ctx.setStrokeColor(gray: 0, alpha: 1)
        drawText("Application", in: ctx, at: CGPoint(x: 72, y: 720), size: 20)
        drawText("Full name:", in: ctx, at: CGPoint(x: 72, y: 650), size: 12)
        rule(140, 420, 647)
        drawText("Date:____________________", in: ctx, at: CGPoint(x: 72, y: 610), size: 12)
        drawText("Email", in: ctx, at: CGPoint(x: 72, y: 570), size: 12)
        rule(140, 420, 567)
        ctx.setLineWidth(0.75)
        ctx.stroke(CGRect(x: 72, y: 519, width: 10, height: 10))
        drawText("Yes", in: ctx, at: CGPoint(x: 88, y: 520), size: 12)
        ctx.stroke(CGRect(x: 140, y: 519, width: 10, height: 10))
        drawText("No", in: ctx, at: CGPoint(x: 156, y: 520), size: 12)
        ctx.endPDFPage()

        ctx.beginPDFPage(nil)
        ctx.setStrokeColor(gray: 0, alpha: 1)
        drawText("Terms of service", in: ctx, at: CGPoint(x: 72, y: 720), size: 16)
        rule(72, 205, 716)
        drawText("These terms apply to every order placed with us.", in: ctx, at: CGPoint(x: 72, y: 690), size: 12)
        rule(40, 572, 660)
        for (row, y) in [CGFloat(600), 580, 560].enumerated() {
            drawText("Item \(row + 1)", in: ctx, at: CGPoint(x: 78, y: y + 5), size: 11)
            drawText("\(row * 10 + 12).00", in: ctx, at: CGPoint(x: 300, y: y + 5), size: 11)
            rule(72, 540, y)
        }
        rule(72, 540, 620)
        for x in [CGFloat(72), 290, 540] {
            ctx.move(to: CGPoint(x: x, y: 560)); ctx.addLine(to: CGPoint(x: x, y: 620)); ctx.strokePath()
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }
}

// MARK: - Layered PDFs

/// How a synthetic layered PDF keeps its layer view (`/OCProperties /D`).
public enum SyntheticLayerLayout: CaseIterable, Sendable {
    /// Layer properties and view written straight into the catalog.
    case direct
    /// The layer properties an object of their own.
    case indirectProperties
    /// The view an object of its own.
    case indirectView
    /// Catalog, page tree and layers packed in a compressed object stream,
    /// found through a cross-reference stream with a PNG predictor, and an
    /// update after it that renames a layer.
    case objectStreams
}

extension SyntheticDocuments {
    /// The layers of `layeredPDF`, in its `/OCGs` order, each filling a
    /// square of its own colour on a light grey page 300 × 100 points.
    public static let layerNames = ["Walls", "Câblage", "Notes"]

    /// A page with three layers: Walls (red, left), Câblage (green, middle,
    /// hidden by default, named in UTF-16) and Notes (blue, right, locked,
    /// under a label). `/Order` is Walls, [Câblage], [(Extras) Notes].
    /// With `.objectStreams` the last layer is renamed "Notes 2" by an
    /// update appended to the file.
    public static func layeredPDF(_ layout: SyntheticLayerLayout = .direct) -> Data {
        func flate(_ data: Data) -> Data {
            let raw = (try? (data as NSData).compressed(using: .zlib) as Data) ?? Data()
            var a: UInt32 = 1, b: UInt32 = 0
            for byte in data { a = (a + UInt32(byte)) % 65_521; b = (b + a) % 65_521 }
            var out = Data([0x78, 0x9C])
            out.append(raw)
            out.append(contentsOf: withUnsafeBytes(of: ((b << 16) | a).bigEndian, Array.init))
            return out
        }
        func hex(_ text: String) -> String { "<FEFF" + text.utf16.map { String(format: "%04X", $0) }.joined() + ">" }
        let content = """
        0.9 g 0 0 300 100 re f
        /OC /L0 BDC 1 0 0 rg 10 10 80 80 re f EMC
        /OC /L1 BDC 0 1 0 rg 110 10 80 80 re f EMC
        /OC /L2 BDC 0 0 1 rg 210 10 80 80 re f EMC

        """
        // Objects: 1 catalog, 2 pages, 3 page, 4 content, 5–7 layers,
        // 8 layer properties or view when on their own.
        let view = "<< /Order [5 0 R [6 0 R] [(Extras) 7 0 R]] /OFF [6 0 R] /Locked [7 0 R] /AS [<< /Event /View /Category [/View] /OCGs [5 0 R 6 0 R 7 0 R] >>] >>"
        let properties: (String) -> String = { "<< /OCGs [5 0 R 6 0 R 7 0 R] /D \($0) >>" }
        var bodies: [Int: String] = [
            2: "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            3: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 100] /Contents 4 0 R /Resources << /Properties << /L0 5 0 R /L1 6 0 R /L2 7 0 R >> >> >>",
            5: "<< /Type /OCG /Name (Walls) >>",
            6: "<< /Type /OCG /Name \(hex("Câblage")) >>",
            7: "<< /Type /OCG /Name (Notes) >>",
        ]
        switch layout {
        case .direct, .objectStreams:
            bodies[1] = "<< /Type /Catalog /Pages 2 0 R /OCProperties \(properties(view)) >>"
        case .indirectProperties:
            bodies[1] = "<< /Type /Catalog /Pages 2 0 R /OCProperties 8 0 R >>"
            bodies[8] = properties(view)
        case .indirectView:
            bodies[1] = "<< /Type /Catalog /Pages 2 0 R /OCProperties \(properties("8 0 R")) >>"
            bodies[8] = view
        }
        let stream = flate(Data(content.utf8))
        var out = Data("%PDF-1.5\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8)
        var offsets: [Int: Int] = [:]
        func write(_ number: Int, _ body: Data) {
            offsets[number] = out.count
            out.append(Data("\(number) 0 obj\n".utf8)); out.append(body); out.append(Data("\nendobj\n".utf8))
        }
        let contentObject = Data("<< /Length \(stream.count) /Filter /FlateDecode >>\nstream\n".utf8) + stream + Data("\nendstream".utf8)

        guard layout == .objectStreams else {
            for number in bodies.keys.sorted() { write(number, Data(bodies[number]!.utf8)) }
            write(4, contentObject)
            let section = out.count
            let count = (offsets.keys.max() ?? 0) + 1
            var table = "xref\n0 \(count)\n0000000000 65535 f \n"
            for number in 1..<count { table += String(format: "%010d 00000 n \n", offsets[number] ?? 0) }
            table += "trailer\n<< /Size \(count) /Root 1 0 R >>\nstartxref\n\(section)\n%%EOF\n"
            out.append(Data(table.utf8))
            return out
        }

        // 1, 2, 5, 6 and 7 packed in object stream 8; 3 and 4 on their own;
        // the cross-reference stream is 9, with a PNG Up predictor.
        let packed = [1, 2, 5, 6, 7]
        var header = "", body = ""
        for number in packed {
            header += "\(number) \(body.utf8.count) "
            body += bodies[number]! + "\n"
        }
        let objectStream = flate(Data((header + body).utf8))
        write(3, Data(bodies[3]!.utf8))
        write(4, contentObject)
        write(8, Data("<< /Type /ObjStm /N \(packed.count) /First \(header.utf8.count) /Length \(objectStream.count) /Filter /FlateDecode >>\nstream\n".utf8)
              + objectStream + Data("\nendstream".utf8))
        func row(_ kind: UInt8, _ field: Int, _ third: Int) -> [UInt8] {
            [kind] + withUnsafeBytes(of: UInt32(field).bigEndian, Array.init) + withUnsafeBytes(of: UInt16(third).bigEndian, Array.init)
        }
        func predicted(_ rows: [[UInt8]]) -> Data {
            var previous = [UInt8](repeating: 0, count: 7), data = Data()
            for row in rows {
                data.append(2)
                data.append(contentsOf: zip(row, previous).map { $0 &- $1 })
                previous = row
            }
            return flate(data)
        }
        func crossReference(_ number: Int, _ rows: [[UInt8]], index: [Int], size: Int, previous: Int?) {
            let section = out.count
            let data = predicted(rows)
            var dictionary = "<< /Type /XRef /Size \(size) /W [1 4 2] /Index [\(index.map(String.init).joined(separator: " "))] /Root 1 0 R"
            dictionary += " /ID [<0123456789ABCDEF0123456789ABCDEF> <0123456789ABCDEF0123456789ABCDEF>]"
            if let previous { dictionary += " /Prev \(previous)" }
            dictionary += " /Filter /FlateDecode /DecodeParms << /Columns 7 /Predictor 12 >> /Length \(data.count) >>"
            out.append(Data("\(number) 0 obj\n\(dictionary)\nstream\n".utf8)); out.append(data)
            out.append(Data("\nendstream\nendobj\nstartxref\n\(section)\n%%EOF\n".utf8))
        }
        let first = out.count
        var rows: [[UInt8]] = [row(0, 0, 65535)]
        for number in 1...9 {
            if let index = packed.firstIndex(of: number) { rows.append(row(2, 8, index)) }
            else if number == 9 { rows.append(row(1, first, 0)) }
            else { rows.append(row(1, offsets[number]!, 0)) }
        }
        crossReference(9, rows, index: [0, 10], size: 10, previous: nil)
        // The update: layer 7 renamed, written on its own.
        write(7, Data("<< /Type /OCG /Name (Notes 2) >>".utf8))
        let second = out.count
        crossReference(10, [row(1, offsets[7]!, 0), row(1, second, 0)], index: [7, 1, 10, 1], size: 11, previous: first)
        return out
    }
}
