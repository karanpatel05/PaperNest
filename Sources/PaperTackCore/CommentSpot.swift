import CoreGraphics
import Foundation

/// Where a comment is pinned on its page: a point in upright, uncropped
/// source space with a top-left origin, like ink, text and recognition. A
/// comment with no spot belongs to the whole page.
///
/// The note's icon is centred on this point, on screen and in an exported
/// PDF alike.
public struct CommentSpot: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    public var point: CGPoint { CGPoint(x: x, y: y) }

    /// A spot that can be stored: finite, and on the page's source.
    public func isValid(in sourceSize: CGSize) -> Bool {
        x.isFinite && y.isFinite && x >= 0 && y >= 0 && x <= Double(sourceSize.width) && y <= Double(sourceSize.height)
    }

    /// The nearest spot on a source of `size`, or nil for one that is not a
    /// number: what a kept note becomes when its page's source shrinks.
    public func keptOn(_ size: CGSize) -> CommentSpot? {
        guard x.isFinite, y.isFinite else { return nil }
        return CommentSpot(x: min(max(x, 0), Double(size.width)), y: min(max(y, 0), Double(size.height)))
    }

    /// Where the note sits on the page as shown (page space, y down), kept
    /// on the cropped page: a later crop, or a rescan to a smaller sheet, can
    /// leave a stored spot outside it, and a note off the page could never be
    /// reached again.
    public func pagePoint(in geometry: PageGeometry) -> CGPoint {
        let raw = point.applying(geometry.sourceToPage)
        let size = geometry.pageSize
        return CGPoint(x: min(max(raw.x, 0), size.width), y: min(max(raw.y, 0), size.height))
    }

    /// The spot for a point on the page as shown, kept on the cropped page.
    public static func at(pagePoint: CGPoint, in geometry: PageGeometry) -> CommentSpot {
        let size = geometry.pageSize
        let onPage = CGPoint(x: min(max(pagePoint.x, 0), size.width), y: min(max(pagePoint.y, 0), size.height))
        let source = onPage.applying(geometry.pageToSource)
        // Rounding at the page's edge can land a hair outside the source.
        let bounds = geometry.sourceSize
        return CommentSpot(CGPoint(x: min(max(source.x, 0), bounds.width), y: min(max(source.y, 0), bounds.height)))
    }
}
