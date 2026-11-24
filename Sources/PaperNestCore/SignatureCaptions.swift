import CoreGraphics
import Foundation

/// Lines of typed text placed with a signature — a printed name, today's
/// date — one under another, laid out on the page as shown (y down).
public enum SignatureCaptions {
    /// Type size for a page of this size: about 12 points on a Letter or A4
    /// page, never under 9.
    public static func fontSize(for pageSize: CGSize) -> Double {
        max(9, Double(pageSize.height) * 0.015)
    }

    /// One frame per line, starting just under `target`, as wide as the
    /// signature but never narrower than a third of the page and never off
    /// it. With no room under the signature, the lines go above it instead.
    public static func frames(count: Int, under target: CGRect, pageSize: CGSize) -> [CGRect] {
        guard count > 0, pageSize.width > 0, pageSize.height > 0 else { return [] }
        let line = CGFloat(fontSize(for: pageSize)) * 1.6, gap: CGFloat = 2
        let width = min(max(target.width, pageSize.width / 3), pageSize.width)
        let x = min(max(target.minX, 0), pageSize.width - width)
        let total = line * CGFloat(count)
        let top = target.maxY + gap + total <= pageSize.height ? target.maxY + gap : max(target.minY - gap - total, 0)
        return (0..<count).map { CGRect(x: x, y: top + line * CGFloat($0), width: width, height: line) }
    }
}
