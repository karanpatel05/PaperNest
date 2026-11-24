import CoreGraphics
import CoreText
import Foundation

/// Page numbers, a header and a footer written on every exported page, as
/// Acrobat's Header & Footer and Bates numbering do.
///
/// An export option, like the watermark: nothing is stored in the document,
/// and the original is never changed. The words are real text, drawn after
/// the page, so a Bates number can be found and copied in the file. No words
/// of the app's own are written — "3", "3 / 12", "ABC000003" — so the export
/// says the same in every language.
public struct PageMarks: Hashable, Sendable {
    public enum NumberStyle: String, CaseIterable, Sendable {
        /// "3".
        case plain
        /// "3 / 12".
        case ofTotal
        /// The prefix and a zero-padded number: "ABC000003".
        case bates
    }

    public enum Position: String, CaseIterable, Sendable {
        case bottomCenter, bottomRight, topRight
    }

    /// Nil writes no page numbers.
    public var numbers: NumberStyle?
    public var numberPosition: Position
    /// The number the first exported page gets.
    public var firstNumber: Int
    public var batesPrefix: String
    public var batesDigits: Int
    /// Centred across the top of each page.
    public var header: String
    /// At the bottom left of each page.
    public var footer: String

    public init(numbers: NumberStyle? = nil, numberPosition: Position = .bottomCenter, firstNumber: Int = 1,
                batesPrefix: String = "", batesDigits: Int = 6, header: String = "", footer: String = "") {
        self.numbers = numbers
        self.numberPosition = numberPosition
        self.firstNumber = firstNumber
        self.batesPrefix = batesPrefix
        self.batesDigits = batesDigits
        self.header = header
        self.footer = footer
    }

    /// Whether there is anything to write.
    public var isActive: Bool {
        numbers != nil || !header.trimmingCharacters(in: .whitespaces).isEmpty
            || !footer.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The number written on the page at `index` (from 0) of an export of
    /// `count` pages, or nil when no numbers are asked for. "Of" counts from
    /// the first number too: an export starting at 10 of 3 pages ends "12 / 12".
    public func number(forPage index: Int, of count: Int) -> String? {
        guard let numbers else { return nil }
        let value = firstNumber + index
        switch numbers {
        case .plain: return "\(value)"
        case .ofTotal: return "\(value) / \(firstNumber + count - 1)"
        case .bates:
            let digits = String(value)
            let padding = String(repeating: "0", count: max(0, min(batesDigits, 12) - digits.count))
            return batesPrefix + padding + digits
        }
    }

    /// How far the marks sit from the paper's edges, in points.
    static let margin: CGFloat = 24
    static let fontSize: CGFloat = 9

    /// Writes the marks for page `index` of `count` on paper of `paper` size,
    /// in a context whose space is y-down from the paper's top-left corner.
    func draw(forPage index: Int, of count: Int, paper: CGSize, in ctx: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, Self.fontSize, nil)
        func line(_ text: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1),
            ]))
        }
        /// Draws `text` with its baseline at `y` (y-down), placed by `x(width)`.
        func put(_ text: String, baseline y: CGFloat, x: (CGFloat) -> CGFloat) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            let ctLine = line(trimmed)
            let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            ctx.saveGState()
            ctx.translateBy(x: x(width), y: y)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(ctLine, ctx)
            ctx.restoreGState()
        }
        let top = Self.margin + Self.fontSize, bottom = paper.height - Self.margin
        put(header, baseline: top) { (paper.width - $0) / 2 }
        put(footer, baseline: bottom) { _ in Self.margin }
        if let number = number(forPage: index, of: count) {
            switch numberPosition {
            case .bottomCenter: put(number, baseline: bottom) { (paper.width - $0) / 2 }
            case .bottomRight: put(number, baseline: bottom) { paper.width - Self.margin - $0 }
            case .topRight: put(number, baseline: top) { paper.width - Self.margin - $0 }
            }
        }
    }

    /// A page picture with the marks written on it.
    func applying(to image: CGImage, forPage index: Int, of count: Int, pageSize: CGSize) throws -> CGImage {
        guard isActive, pageSize.width > 0, pageSize.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // Bitmap space is y-up in pixels; the marks are laid out y-down in points.
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: CGFloat(image.width) / pageSize.width, y: -CGFloat(image.height) / pageSize.height)
        draw(forPage: index, of: count, paper: pageSize, in: ctx)
        guard let marked = ctx.makeImage() else { throw ExportError.writeFailed }
        return marked
    }
}
