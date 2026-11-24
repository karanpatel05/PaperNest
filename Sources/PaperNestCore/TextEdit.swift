import CoreGraphics
import Foundation

/// A patch over a page's own words, carried by the text box that replaces
/// them: a rectangle in upright source space and the opaque colour of the
/// paper around it.
///
/// It belongs to the place on the page, not to the box's frame: the box can
/// be moved and resized and the patch stays over the words it hides.
public struct TextCover: Hashable, Codable, Sendable {
    public var rect: CGRect
    public var color: RGBAColor

    public init(rect: CGRect, color: RGBAColor) {
        self.rect = rect
        self.color = color
    }
}

/// The arithmetic of editing a PDF's own words by covering them and typing
/// over them. Nothing here reads a file or a picture; the renderer gathers
/// those and asks these questions.
public enum TextEdit {
    /// A word counts as covered when at least this share of its box is under
    /// patches. Less than that is a neighbour the patch only touches.
    public static let coveredShare = 0.6

    /// Whether most of `box` lies under `covers`, all in one space.
    public static func isCovered(_ box: CGRect, by covers: [CGRect]) -> Bool {
        let area = box.width * box.height
        guard area > 0, area.isFinite else { return false }
        let under = covers.reduce(0.0) { sum, cover in
            let overlap = box.intersection(cover)
            return overlap.isNull ? sum : sum + overlap.width * overlap.height
        }
        return min(under, area) / area >= coveredShare
    }

    /// The patch for one line of words: the line's box and a little more on
    /// every side, so the anti-aliased edges of its letters are hidden too
    /// without reaching the lines above and below.
    public static func coverRect(forLine box: CGRect) -> CGRect {
        let reach = min(2, max(0.5, box.height * 0.08))
        return box.insetBy(dx: -reach, dy: -reach)
    }

    /// The paper's colour around a line: the commonest colour in a ring of
    /// pixels outside it, opaque. Colours are pooled in small steps first, so
    /// a scan's noise does not split one paper into many, and a letter that
    /// reaches into the ring does not win.
    public static func backgroundColor(fromRing pixels: [RGBAColor]) -> RGBAColor? {
        guard !pixels.isEmpty else { return nil }
        let steps = 24.0
        func bucket(_ c: RGBAColor) -> Int {
            func q(_ v: Double) -> Int { Int((min(max(v, 0), 1) * steps).rounded()) }
            return (q(c.red) * 100 + q(c.green)) * 100 + q(c.blue)
        }
        var pools: [Int: (count: Int, red: Double, green: Double, blue: Double)] = [:]
        for pixel in pixels where [pixel.red, pixel.green, pixel.blue].allSatisfy(\.isFinite) {
            let key = bucket(pixel)
            let pool = pools[key] ?? (0, 0, 0, 0)
            pools[key] = (pool.count + 1, pool.red + pixel.red, pool.green + pixel.green, pool.blue + pixel.blue)
        }
        guard let winner = pools.max(by: { a, b in a.value.count != b.value.count ? a.value.count < b.value.count : a.key < b.key })?.value
        else { return nil }
        let n = Double(winner.count)
        return RGBAColor(red: winner.red / n, green: winner.green / n, blue: winner.blue / n, alpha: 1)
    }

    /// The nearest of the app's three type families to a PDF's font, by its
    /// PostScript name — a subset prefix ("ABCDEF+") is ignored.
    public static func style(fromFontName name: String) -> (family: TextBox.FontFamily, isBold: Bool, isItalic: Bool) {
        var base = name
        if let plus = base.firstIndex(of: "+"), base.distance(from: base.startIndex, to: plus) == 6 {
            base = String(base[base.index(after: plus)...])
        }
        let lower = base.lowercased()
        let family: TextBox.FontFamily
        if ["courier", "mono", "menlo", "consolas", "inconsolata", "code"].contains(where: lower.contains) {
            family = .monospaced
        } else if lower.contains("sans") {
            family = .sans
        } else if ["times", "georgia", "garamond", "serif", "roman", "baskerville", "palatino", "cambria",
                   "minion", "caslon", "didot", "bodoni", "century", "charter", "book"].contains(where: lower.contains) {
            family = .serif
        } else {
            family = .sans
        }
        let isBold = ["bold", "black", "heavy", "semibold", "demibold"].contains(where: lower.contains)
        let isItalic = ["italic", "oblique"].contains(where: lower.contains)
        return (family, isBold, isItalic)
    }

    /// A type size from a line's height, for when the file does not say: a
    /// line of text is about 1.2 times as tall as its type.
    public static func fontSize(forLineHeight height: Double) -> Double {
        guard height.isFinite, height > 0 else { return height.isFinite ? 1 : 12 }
        return max(1, height / 1.2)
    }

    /// Where the replacement text goes: the selected lines' place, tall
    /// enough for `lineCount` lines at `fontSize`, and a little wider than
    /// they were, so a word or two more does not wrap at once.
    public static func frame(forLines lines: [CGRect], fontSize: Double, lineCount: Int) -> CGRect {
        let union = lines.reduce(CGRect.null) { $0.union($1) }
        guard !union.isNull else { return .zero }
        let height = max(union.height, Double(max(lineCount, 1)) * fontSize * 1.25)
        return CGRect(x: union.minX, y: union.minY, width: union.width + fontSize, height: height)
    }
}

extension PageTextLayout {
    /// The layout less the page's own words that lie mostly under `covers`
    /// (normalized, like the boxes). Typed text stays: it is what replaced
    /// them.
    public func uncovered(by covers: [NormalizedRect]) -> PageTextLayout {
        guard !covers.isEmpty else { return self }
        func rect(_ r: NormalizedRect) -> CGRect { CGRect(x: r.x, y: r.y, width: r.width, height: r.height) }
        let patches = covers.map(rect)
        return PageTextLayout(lines: lines.compactMap { line in
            guard line.origin == .embedded || line.origin == .recognized else { return line }
            let kept = line.fragments.filter { !TextEdit.isCovered(rect($0.box), by: patches) }
            guard !kept.isEmpty else { return nil }
            var copy = line
            copy.fragments = kept
            return copy
        })
    }
}
