import CoreGraphics
import Foundation

/// A callout: a text box with a line to the spot on the page it is about,
/// as Acrobat's Callout tool draws one. The box is an ordinary `TextBox`
/// whose `callout` holds the spot; everything here is in source points.
public enum Callout {
    /// Room between the words and the border drawn round them.
    public static let padding: CGFloat = 3

    /// The border drawn round a callout's words, just outside its frame so
    /// it never runs through them.
    public static func border(of box: TextBox) -> CGRect {
        box.frame.insetBy(dx: -padding, dy: -padding)
    }

    /// How thick a callout's border and leader are, following its words.
    public static func lineWidth(of box: TextBox) -> CGFloat {
        max(0.75, min(2.5, CGFloat(box.fontSize) / 14))
    }

    /// The arrowhead's length, following its line.
    public static func arrowLength(of box: TextBox) -> CGFloat {
        lineWidth(of: box) * 6 + 2
    }

    /// The leader: from the border's nearest point to the spot. Nil when the
    /// spot is inside the border, where there is no line to draw.
    public static func leader(of box: TextBox) -> (start: CGPoint, end: CGPoint)? {
        guard let point = box.callout else { return nil }
        let rect = border(of: box)
        guard !rect.contains(point) else { return nil }
        let start = CGPoint(x: min(max(point.x, rect.minX), rect.maxX), y: min(max(point.y, rect.minY), rect.maxY))
        return (start, point)
    }

    /// The arrowhead at the spot: its tip and the two corners behind it.
    public static func arrowhead(of box: TextBox) -> [CGPoint]? {
        guard let line = leader(of: box) else { return nil }
        let dx = line.end.x - line.start.x, dy = line.end.y - line.start.y
        let length = hypot(dx, dy)
        guard length > 0.01 else { return nil }
        let size = min(arrowLength(of: box), length)
        let ux = dx / length, uy = dy / length
        let back = CGPoint(x: line.end.x - ux * size, y: line.end.y - uy * size)
        let half = size * 0.45
        return [line.end, CGPoint(x: back.x - uy * half, y: back.y + ux * half),
                CGPoint(x: back.x + uy * half, y: back.y - ux * half)]
    }

    /// Everything a callout draws: border, leader and arrowhead, with room
    /// for the lines' width. A box that is not a callout draws its frame.
    public static func drawnBounds(of box: TextBox) -> CGRect {
        guard box.callout != nil else { return box.frame }
        var bounds = border(of: box)
        if let head = arrowhead(of: box) { bounds = head.reduce(bounds) { $0.union(CGRect(origin: $1, size: .zero)) } }
        if let line = leader(of: box) { bounds = bounds.union(CGRect(origin: line.end, size: .zero)) }
        let width = lineWidth(of: box)
        return bounds.insetBy(dx: -width, dy: -width)
    }

    /// Where a new callout's words go for a spot tapped at `point` on a page
    /// of `page` size: above and to the right of it, or wherever there is
    /// room on the page, with a gap for the leader.
    public static func frame(pointingAt point: CGPoint, size: CGSize, page: CGSize) -> CGRect {
        let gap: CGFloat = 36
        let x = point.x + gap + size.width <= page.width ? point.x + gap : point.x - gap - size.width
        let y = point.y - gap - size.height >= 0 ? point.y - gap - size.height : point.y + gap
        let clampedX = min(max(x, padding), max(padding, page.width - size.width - padding))
        let clampedY = min(max(y, padding), max(padding, page.height - size.height - padding))
        return CGRect(x: clampedX, y: clampedY, width: size.width, height: size.height)
    }
}
