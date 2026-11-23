import CoreGraphics
import Foundation
import Testing
@testable import PaperNestCore

/// The zoom window's box: where it starts, how Next, Back and New Line move
/// it along the lines of a page, how it is kept on the paper, and how the
/// strip maps onto the page through crop and turn.
@Suite struct ZoomWindowTests {
    /// An A4 page in points, and a strip four times as wide as it is tall.
    private let page = CGSize(width: 600, height: 800)
    private let aspect = 4.0

    private func close(_ a: CGPoint, _ b: CGPoint, _ tolerance: Double = 1e-6) -> Bool {
        abs(a.x - b.x) < tolerance && abs(a.y - b.y) < tolerance
    }

    @Test func aNewBoxStartsAtTheTopLeftMargin() {
        let box = ZoomWindow.start(on: page, aspect: aspect)
        #expect(box.origin == CGPoint(x: 36, y: 36))
        #expect(box.width == 210)
        #expect(box.rect(aspect: aspect) == CGRect(x: 36, y: 36, width: 210, height: 52.5),
                "the height follows from the strip, never stored")
    }

    @Test func nextMovesAlongTheLineThenStopsAtTheMarginThenStartsTheNextLine() {
        var box = ZoomWindow.start(on: page, aspect: aspect)
        box = box.advanced(on: page, aspect: aspect)
        #expect(box.origin == CGPoint(x: 36 + 147, y: 36), "by seven tenths of the box")
        box = box.advanced(on: page, aspect: aspect)
        #expect(box.origin == CGPoint(x: 600 - 36 - 210, y: 36), "the last step stops at the right margin")
        box = box.advanced(on: page, aspect: aspect)
        #expect(box.origin == CGPoint(x: 36, y: 36 + 52.5), "then the next line, at the left margin")
    }

    @Test func backGoesTheOtherWayAndUpToTheEndOfTheLineAbove() {
        let start = ZoomWindow.start(on: page, aspect: aspect)
        #expect(start.retreated(on: page, aspect: aspect) == start, "nowhere to go from the top-left")
        let second = start.newLine(on: page, aspect: aspect)
        let back = second.retreated(on: page, aspect: aspect)
        #expect(back.origin == CGPoint(x: 354, y: 36), "the end of the line above")
        let along = back.retreated(on: page, aspect: aspect)
        #expect(along.origin == CGPoint(x: 354 - 147, y: 36))
        #expect(along.retreated(on: page, aspect: aspect).retreated(on: page, aspect: aspect).origin.x == 36,
                "never past the left margin")
    }

    @Test func newLineAtTheFootOfThePageStaysOnTheLastLine() {
        var box = ZoomWindow.start(on: page, aspect: aspect)
        for _ in 0..<40 { box = box.newLine(on: page, aspect: aspect) }
        #expect(box.origin.x == 36)
        #expect(box.rect(aspect: aspect).maxY == 800, "on the paper, at its foot")
    }

    @Test func aDraggedBoxStaysOnThePaper() {
        let box = ZoomWindow.start(on: page, aspect: aspect)
        #expect(box.moved(by: CGSize(width: 100, height: 200), on: page, aspect: aspect).origin == CGPoint(x: 136, y: 236))
        #expect(box.moved(by: CGSize(width: -500, height: -500), on: page, aspect: aspect).origin == .zero)
        let far = box.moved(by: CGSize(width: 5_000, height: 5_000), on: page, aspect: aspect).rect(aspect: aspect)
        #expect(far.maxX == 600 && far.maxY == 800)
        #expect(box.moved(by: CGSize(width: CGFloat.nan, height: 3), on: page, aspect: aspect) == box)
    }

    @Test func zoomingChangesTheBoxWithinItsLimits() {
        var box = ZoomWindow.start(on: page, aspect: aspect)
        let smaller = box.zoomed(in: true, on: page, aspect: aspect)
        #expect(smaller.width == 210 / 1.25 && smaller.origin == box.origin, "zooming in magnifies more")
        for _ in 0..<20 { box = box.zoomed(in: true, on: page, aspect: aspect) }
        #expect(box.width == 600 * 0.15)
        #expect(!box.canZoom(in: true, on: page) && box.canZoom(in: false, on: page))
        for _ in 0..<20 { box = box.zoomed(in: false, on: page, aspect: aspect) }
        #expect(box.width == 600 * 0.7)
        #expect(box.rect(aspect: aspect).maxX <= 600, "a larger box is pulled back onto the page")
        #expect(!box.canZoom(in: false, on: page))
    }

    @Test func onlyAStrokeEndingAtTheStripsRightEdgeMovesTheBoxOn() {
        let box = ZoomWindow.start(on: page, aspect: aspect)  // x 36…246, y 36…88.5
        #expect(box.isInAdvanceZone(CGPoint(x: 240, y: 60), aspect: aspect))
        #expect(box.isInAdvanceZone(CGPoint(x: 246 - 210 * 0.2, y: 60), aspect: aspect))
        #expect(!box.isInAdvanceZone(CGPoint(x: 150, y: 60), aspect: aspect), "the middle of the strip")
        #expect(!box.isInAdvanceZone(CGPoint(x: 240, y: 400), aspect: aspect), "far below the box")
        #expect(!box.isInAdvanceZone(CGPoint(x: 400, y: 60), aspect: aspect), "beyond the box")
    }

    /// The strip shows the box: its corners are the strip's corners, and the
    /// scale is the same both ways, so a pen draws at its true width.
    @Test func theBoxFillsTheStripAtOneScale() {
        let box = ZoomWindow(origin: CGPoint(x: 100, y: 200), width: 150)
        let strip = CGSize(width: 600, height: 150)
        let map = box.pageToStrip(stripSize: strip)
        let rect = box.rect(aspect: 4)
        #expect(close(CGPoint(x: rect.minX, y: rect.minY).applying(map), .zero))
        #expect(close(CGPoint(x: rect.maxX, y: rect.maxY).applying(map), CGPoint(x: 600, y: 150)))
        #expect(map.a == 4 && map.d == 4 && map.b == 0 && map.c == 0)
    }

    /// On a cropped, turned page a point written in the strip is stored where
    /// the reader sees it on the page, and back again.
    @Test(arguments: QuarterTurns.allCases) func theStripMapsThroughCropAndTurn(_ rotation: QuarterTurns) {
        let geometry = PageGeometry(sourceSize: CGSize(width: 700, height: 900),
                                    crop: NormalizedRect(x: 0.1, y: 0.05, width: 0.8, height: 0.9), rotation: rotation)
        let strip = CGSize(width: 800, height: 200)
        let box = ZoomWindow.start(on: geometry.pageSize, aspect: 4)
        let map = box.sourceToStrip(geometry: geometry, stripSize: strip)
        let source = CGPoint(x: 300, y: 240)
        let onPage = source.applying(geometry.sourceToPage)
        let expected = CGPoint(x: (onPage.x - box.origin.x) * strip.width / box.width,
                               y: (onPage.y - box.origin.y) * strip.width / box.width)
        #expect(close(source.applying(map), expected, 1e-6))
        #expect(close(expected.applying(map.inverted()), source, 1e-6))
        // The middle of the strip is the middle of the box on the page.
        let middle = CGPoint(x: strip.width / 2, y: strip.height / 2).applying(map.inverted()).applying(geometry.sourceToPage)
        let rect = box.rect(aspect: 4)
        #expect(close(middle, CGPoint(x: rect.midX, y: rect.midY), 1e-6))
    }
}
