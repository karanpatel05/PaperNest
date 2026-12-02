import CoreGraphics
import Foundation

/// The zoom window for handwriting, as in GoodNotes: a box on the page and,
/// below it, a strip that shows the box magnified. Writing in the strip lands
/// in the box, small and neat, so a line of handwriting fits a line of paper.
/// When the writing reaches the strip's right edge the box moves on along the
/// line, and at the end of the line it starts the next one.
///
/// Everything here is in **page space**: the page as the reader sees it, crop
/// and turn applied, y down. That is the space the reader writes left to
/// right in. Ink is stored in source space, so the strip's mapping goes
/// through `PageGeometry` like every other layer over a page.
///
/// The box's height is never stored. It follows from the strip it is shown
/// in (`aspect`, the strip's width over its height), so the magnification is
/// the same both ways and a pen draws at its true width.
public struct ZoomWindow: Hashable, Sendable {
    /// The box's top-left corner, in page points.
    public var origin: CGPoint
    /// The box's width, in page points.
    public var width: Double

    /// How much of the page's width a new box covers.
    public static let defaultWidthShare = 0.35
    /// The narrowest and widest a box may be, as shares of the page's width.
    public static let widthShares: ClosedRange<Double> = 0.15...0.7
    /// The margin the box starts lines at and wraps before, as a share of
    /// the page's width: the same on the left, the right and the top.
    public static let marginShare = 0.06
    /// How far Next moves the box, as a share of its width. The rest stays in
    /// view, so the end of the last word is still there to write after.
    public static let stepShare = 0.7
    /// The right part of the box that moves it on when a stroke ends there.
    public static let advanceZoneShare = 0.22
    /// One press of Zoom In or Zoom Out.
    public static let zoomFactor = 1.25

    public init(origin: CGPoint, width: Double) {
        self.origin = origin
        self.width = width
    }

    /// A box at the top-left margin of a page, the size a new one is.
    public static func start(on page: CGSize, aspect: Double) -> ZoomWindow {
        let margin = page.width * marginShare
        return ZoomWindow(origin: CGPoint(x: margin, y: margin), width: page.width * defaultWidthShare)
            .clamped(on: page, aspect: aspect)
    }

    /// The box on the page, for a strip of this shape.
    public func rect(aspect: Double) -> CGRect {
        let height = aspect > 0 && aspect.isFinite ? width / aspect : width
        return CGRect(x: origin.x, y: origin.y, width: width, height: height)
    }

    /// The box held on the page: no wider than the widest share, no narrower
    /// than the narrowest, and wholly on the paper.
    public func clamped(on page: CGSize, aspect: Double) -> ZoomWindow {
        guard page.width > 0, page.height > 0 else { return self }
        var result = self
        let low = page.width * Self.widthShares.lowerBound, high = page.width * Self.widthShares.upperBound
        result.width = min(max(width.isFinite ? width : high, low), high)
        // A strip so short that the box would be taller than the page.
        let box = result.rect(aspect: aspect)
        if box.height > page.height { result.width = max(page.height * max(aspect, 0.01), 1) }
        let held = result.rect(aspect: aspect)
        result.origin.x = min(max(origin.x.isFinite ? origin.x : 0, 0), max(page.width - held.width, 0))
        result.origin.y = min(max(origin.y.isFinite ? origin.y : 0, 0), max(page.height - held.height, 0))
        return result
    }

    /// Next: along the line by `stepShare` of the box. The last step of a
    /// line stops at the right margin; the one after starts the next line.
    public func advanced(on page: CGSize, aspect: Double) -> ZoomWindow {
        let margin = page.width * Self.marginShare
        let lineEnd = page.width - margin - width
        if origin.x >= lineEnd - 0.5 { return newLine(on: page, aspect: aspect) }
        var result = self
        let step = width * Self.stepShare
        // Less than half a step short of the margin is not worth a step of
        // its own: the box goes to the margin.
        let next = origin.x + step
        result.origin.x = next + step / 2 > lineEnd ? lineEnd : next
        return result.clamped(on: page, aspect: aspect)
    }

    /// Back: along the line the other way. From the start of a line it goes
    /// to the end of the line above; from the top-left it stays.
    public func retreated(on page: CGSize, aspect: Double) -> ZoomWindow {
        let margin = page.width * Self.marginShare
        var result = self
        if origin.x <= margin + 0.5 {
            let height = rect(aspect: aspect).height
            guard origin.y > margin + 0.5 else { return clamped(on: page, aspect: aspect) }
            result.origin = CGPoint(x: page.width - margin - width, y: max(origin.y - height, margin))
        } else {
            result.origin.x = max(origin.x - width * Self.stepShare, margin)
        }
        return result.clamped(on: page, aspect: aspect)
    }

    /// New Line: the left margin, one box lower. At the foot of the page it
    /// stays on the last line there is room for.
    public func newLine(on page: CGSize, aspect: Double) -> ZoomWindow {
        var result = self
        result.origin = CGPoint(x: page.width * Self.marginShare, y: origin.y + rect(aspect: aspect).height)
        return result.clamped(on: page, aspect: aspect)
    }

    /// The box dragged by `delta` page points, kept on the page.
    public func moved(by delta: CGSize, on page: CGSize, aspect: Double) -> ZoomWindow {
        guard delta.width.isFinite, delta.height.isFinite else { return self }
        var result = self
        result.origin.x += delta.width
        result.origin.y += delta.height
        return result.clamped(on: page, aspect: aspect)
    }

    /// Zoom In makes the box smaller, so the strip magnifies more; Zoom Out
    /// makes it larger. The top-left corner stays where it is if it can.
    public func zoomed(in zoomingIn: Bool, on page: CGSize, aspect: Double) -> ZoomWindow {
        var result = self
        result.width = zoomingIn ? width / Self.zoomFactor : width * Self.zoomFactor
        return result.clamped(on: page, aspect: aspect)
    }

    /// Whether the box can be made smaller or larger than it is.
    public func canZoom(in zoomingIn: Bool, on page: CGSize) -> Bool {
        zoomingIn ? width > page.width * Self.widthShares.lowerBound + 0.5
                  : width < page.width * Self.widthShares.upperBound - 0.5
    }

    /// Whether a stroke that ends at `point` (page points) has reached the
    /// strip's right edge, and the box should move on.
    public func isInAdvanceZone(_ point: CGPoint, aspect: Double) -> Bool {
        let box = rect(aspect: aspect)
        return point.x >= box.maxX - width * Self.advanceZoneShare && point.x <= box.maxX + width * 0.05
            && point.y >= box.minY - box.height * 0.25 && point.y <= box.maxY + box.height * 0.25
    }

    /// From page space to the strip's own space: the box fills the strip.
    public func pageToStrip(stripSize: CGSize) -> CGAffineTransform {
        guard width > 0, stripSize.width > 0, stripSize.height > 0 else { return .identity }
        let scale = stripSize.width / width
        return CGAffineTransform(translationX: -origin.x, y: -origin.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
    }

    /// From the page's upright, uncropped source — where ink is stored — to
    /// the strip, through the page's own geometry.
    public func sourceToStrip(geometry: PageGeometry, stripSize: CGSize) -> CGAffineTransform {
        geometry.sourceToPage.concatenating(pageToStrip(stripSize: stripSize))
    }
}
