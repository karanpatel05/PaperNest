import CoreGraphics
import Foundation
import ImageIO
import PaperNestCore
import UniformTypeIdentifiers

/// Where a PDF page draws its pictures: each image XObject's `Do`, placed by
/// the transformation in force when it is drawn, in PDF user space.
///
/// Reads the content stream with `CGPDFScanner`, following `q`, `Q` and `cm`,
/// and up to four levels of form XObjects, which many writers wrap pictures
/// in. Inline images (`BI … EI`) are not reported: they are small marks, not
/// pictures anyone edits.
enum PDFPictureFinder {
    static func rects(on page: CGPDFPage) -> [CGRect] {
        let context = Context()
        guard let table = CGPDFOperatorTableCreate() else { return [] }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in Context.from(info).save() }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in Context.from(info).restore() }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            var values = [CGPDFReal](repeating: 0, count: 6)
            for index in (0..<6).reversed() {
                guard CGPDFScannerPopNumber(scanner, &values[index]) else { return }
            }
            Context.from(info).concat(CGAffineTransform(a: values[0], b: values[1], c: values[2],
                                                        d: values[3], tx: values[4], ty: values[5]))
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            Context.from(info).draw(scanner)
        }
        context.table = table
        let stream = CGPDFContentStreamCreateWithPage(page)
        context.scan(stream)
        CGPDFContentStreamRelease(stream)
        CGPDFOperatorTableRelease(table)
        return context.found
    }

    /// The scanner's state, handed to each callback through `info`.
    private final class Context {
        var transform = CGAffineTransform.identity
        var saved: [CGAffineTransform] = []
        var found: [CGRect] = []
        var table: CGPDFOperatorTableRef?
        var depth = 0

        static func from(_ info: UnsafeMutableRawPointer?) -> Context {
            Unmanaged<Context>.fromOpaque(info!).takeUnretainedValue()
        }

        func save() { saved.append(transform) }
        func restore() { if let last = saved.popLast() { transform = last } }
        func concat(_ matrix: CGAffineTransform) { transform = matrix.concatenating(transform) }

        func scan(_ stream: CGPDFContentStreamRef) {
            guard let table else { return }
            let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque())
            CGPDFScannerScan(scanner)
            CGPDFScannerRelease(scanner)
        }

        func draw(_ scanner: CGPDFScannerRef) {
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            let stream = CGPDFScannerGetContentStream(scanner)
            guard let object = CGPDFContentStreamGetResource(stream, "XObject", name) else { return }
            var xobject: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &xobject), let xobject,
                  let dictionary = CGPDFStreamGetDictionary(xobject) else { return }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Image":
                found.append(CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform))
            case "Form" where depth < 4:
                let before = transform
                var matrix: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(dictionary, "Matrix", &matrix), let matrix, CGPDFArrayGetCount(matrix) == 6 {
                    var v = [CGPDFReal](repeating: 0, count: 6)
                    for index in 0..<6 { _ = CGPDFArrayGetNumber(matrix, index, &v[index]) }
                    concat(CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]))
                }
                var resources: CGPDFDictionaryRef?
                _ = CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
                let inner = CGPDFContentStreamCreateWithStream(xobject, resources ?? dictionary, stream)
                depth += 1
                let savedDepth = saved.count
                scan(inner)
                saved.removeLast(max(0, saved.count - savedDepth))
                depth -= 1
                CGPDFContentStreamRelease(inner)
                transform = before
            default:
                break
            }
        }
    }
}

extension PageRenderer {
    /// A picture lifted off a page for Edit Picture: its pixels as PNG, where
    /// it was, and the patch that hides that place.
    public struct PictureLift: Sendable {
        public var png: Data
        public var frame: CGRect
        public var cover: TextCover
    }

    /// The pictures a PDF page draws that someone could edit, normalized to
    /// the upright source like text boxes, top-left first. A picture smaller
    /// than 12 points on a side is a mark rather than a picture; one covering
    /// most of the page is a scan, and the page itself.
    public func pictures(on page: Page) async throws -> [NormalizedRect] {
        guard case .pdfPage(_, let index) = page.content, let data = try await sourcePDFData(for: page),
              let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              let pdfPage = document.page(at: index + 1) else { return [] }
        let crop = pdfPage.getBoxRect(.cropBox)
        let upright = PageGeometry.uprightPDFSize(box: crop, rotationDegrees: Int(pdfPage.rotationAngle))
        guard upright.width > 0, upright.height > 0 else { return [] }
        let toSource = PageGeometry.pdfToSource(box: crop, rotationDegrees: Int(pdfPage.rotationAngle))
        let sheet = CGRect(origin: .zero, size: upright)
        var seen = Set<String>()
        return PDFPictureFinder.rects(on: pdfPage).compactMap { rect -> NormalizedRect? in
            let shown = rect.applying(toSource).intersection(sheet)
            guard !shown.isNull, shown.width >= 12, shown.height >= 12,
                  shown.width * shown.height < sheet.width * sheet.height * 0.85 else { return nil }
            let key = "\(Int(shown.minX)),\(Int(shown.minY)),\(Int(shown.width)),\(Int(shown.height))"
            guard seen.insert(key).inserted else { return nil }
            return .exact(x: shown.minX / upright.width, y: shown.minY / upright.height,
                          width: shown.width / upright.width, height: shown.height / upright.height)
        }
        .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
    }

    /// `picture`'s pixels lifted off `page`'s own content, at up to 300 dpi,
    /// with a patch over its place in the colour of the paper around it.
    public func pictureLift(for page: Page, picture: NormalizedRect) async throws -> PictureLift {
        guard case .pdfPage(let assetID, let index) = page.content else { throw RenderError.sourceDamaged }
        let data = try await cache.pdfData(assetID, store: store)
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              index + 1 <= document.numberOfPages else { throw RenderError.sourceDamaged }
        let frame = picture.denormalized(in: page.sourceSize)
        guard frame.width > 0, frame.height > 0 else { throw RenderError.sourceDamaged }
        // 300 dpi, but never a side over 4,000 pixels.
        let ppp = min(300.0 / 72, 4000 / max(frame.width, frame.height))
        let image = try Self.rasterizePDFPage(document, pageNumber: index + 1, sourceSize: page.sourceSize,
                                              region: frame, pixelsPerPoint: ppp)
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)
        else { throw RenderError.contextCreationFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.contextCreationFailed }

        // The paper's colour from a ring around the picture, on the page as shown.
        let sample: CGFloat = 2
        let shown = try await renderImage(page, pixelsPerPoint: sample)
        let toPixels = page.geometry.sourceToPage.concatenating(CGAffineTransform(scaleX: sample, y: sample))
        let patch = frame.insetBy(dx: -1, dy: -1)
        let ring = PagePixels(shown)?.ring(around: patch.applying(toPixels), width: 3 * sample) ?? []
        let paper = TextEdit.backgroundColor(fromRing: ring) ?? RGBAColor(red: 1, green: 1, blue: 1)
        return PictureLift(png: out as Data, frame: frame, cover: TextCover(rect: patch, color: paper))
    }
}
