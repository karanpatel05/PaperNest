import CoreGraphics
import Foundation

/// Tape for studying: strips of opaque highlighter ink laid over what is to
/// be remembered, each hidden until it is tapped. Which strips are showing
/// is the reader's state while the document is open, never saved, so a
/// document always opens with its tape down.
public enum Tape {
    /// Whether `point` (source space) is on the strip: within half its width
    /// of one of its segments, its ends square.
    public static func contains(_ stroke: InkStroke, _ point: CGPoint) -> Bool {
        guard stroke.drawsAsTape else { return false }
        return outlines(of: stroke).contains { polygon in contains(point, polygon: polygon) }
    }

    /// The strip's outline: one four-cornered polygon per segment, in source
    /// space. A single point is a square the strip's width across.
    public static func outlines(of stroke: InkStroke) -> [[CGPoint]] {
        let half = stroke.width / 2
        let points = stroke.points.map { CGPoint(x: $0.x, y: $0.y) }
        guard let first = points.first, half > 0, half.isFinite else { return [] }
        guard points.count > 1 else {
            return [[CGPoint(x: first.x - half, y: first.y - half), CGPoint(x: first.x + half, y: first.y - half),
                     CGPoint(x: first.x + half, y: first.y + half), CGPoint(x: first.x - half, y: first.y + half)]]
        }
        return zip(points, points.dropFirst()).compactMap { a, b -> [CGPoint]? in
            let dx = b.x - a.x, dy = b.y - a.y
            let length = hypot(dx, dy)
            guard length > 0 else { return nil }
            let nx = -dy / length * half, ny = dx / length * half
            return [CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: b.x + nx, y: b.y + ny),
                    CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: a.x - nx, y: a.y - ny)]
        }
    }

    private static func contains(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > point.y) != (b.y > point.y),
               point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}
