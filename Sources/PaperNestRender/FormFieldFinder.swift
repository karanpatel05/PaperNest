import CoreGraphics
import Foundation
import PaperNestCore

/// The blanks of a form printed flat on a page (`FormFieldDetector`), found
/// from the page's original as a reader sees it and the words it carries.
///
/// Only the paper is looked at: the PDF's text, or what recognition read off
/// a scan, and the original's pixels. What has been typed or drawn on the
/// page in PaperNest is not, so filling one blank never makes the others move
/// or disappear; whoever shows the blanks hides the ones already filled.
extension PageRenderer {
    /// Points of resolution looked at per point of paper.
    static let fieldDetectionScale: CGFloat = 2
    /// The most pixels looked at for one page.
    static let fieldDetectionPixels: CGFloat = 6_000_000

    public func detectFormFields(on page: Page) async throws -> [DetectedFormField] {
        if case .template = page.content { return [] }
        let size = page.sourceSize
        guard size.width > 0, size.height > 0 else { return [] }
        let scale = min(Self.fieldDetectionScale, (Self.fieldDetectionPixels / (size.width * size.height)).squareRoot())
        let image = try await uprightSourceRaster(for: page, pixelsPerPoint: scale)
        let layout = try await textLayout(for: page)
        let words = Self.words(of: layout, size: size)
        let visible = page.geometry.cropRect
        return try await Task.detached(priority: .userInitiated) {
            // The image may have been decoded at its own size: what matters
            // is how many of its pixels make one point of the page.
            let raster = try Self.luminance(of: image, pixelsPerPoint: CGFloat(image.width) / size.width)
            return FormFieldDetector.detect(in: raster, words: words, visible: visible)
        }.value
    }

    /// The paper's words, joined from the layout's fragments (a PDF's come a
    /// character each), with a blank's underscores split from its label.
    static func words(of layout: PageTextLayout, size: CGSize) -> [FormFieldDetector.Word] {
        var words: [FormFieldDetector.Word] = []
        for line in layout.lines where line.origin == .embedded || line.origin == .recognized {
            var text = ""
            var frame = CGRect.null
            func flush() {
                if !text.isEmpty, !frame.isNull { words += FormFieldDetector.Word.splittingUnderscores(text, frame: frame) }
                text = ""
                frame = .null
            }
            for fragment in line.fragments {
                text += fragment.text
                frame = frame.union(fragment.box.denormalized(in: size))
                if fragment.spaceAfter { flush() }
            }
            flush()
        }
        return words
    }

    /// `image` drawn as brightness, rows top first.
    static func luminance(of image: CGImage, pixelsPerPoint: CGFloat) throws -> FormFieldDetector.Raster {
        let width = image.width, height = image.height
        guard width > 0, height > 0, CGFloat(width * height) <= fieldDetectionPixels * 1.5 else { throw RenderError.outputTooLarge }
        var bytes = [UInt8](repeating: 255, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw RenderError.outputTooLarge }
        return FormFieldDetector.Raster(width: width, height: height, pixelsPerPoint: pixelsPerPoint, luminance: bytes)
    }
}
