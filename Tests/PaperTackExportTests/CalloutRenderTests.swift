import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackRender

/// A callout drawn on its page, as the page shows it and as it is exported:
/// its border, its leader and its arrowhead in its words' colour; a plain
/// box draws none of them.
@Suite struct CalloutRenderTests {
    private func dark(_ image: CGImage, at points: [CGPoint], scale: CGFloat) throws -> [Bool] {
        let raster = try PageRenderer.luminance(of: image, pixelsPerPoint: scale)
        return points.map { point in
            let x = Int(point.x * scale), y = Int(point.y * scale)
            // Any of the pixels around the point: a 1-point line at 2x.
            return (-2...2).contains { dy in (-2...2).contains { dx in
                let px = x + dx, py = y + dy
                return px >= 0 && py >= 0 && px < raster.width && py < raster.height && raster.luminance[py * raster.width + px] < 170
            } }
        }
    }

    @Test func aCalloutDrawsItsBorderLeaderAndArrowhead() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF([" "])
        let spot = CGPoint(x: 100, y: 500)
        let frame = CGRect(x: 300, y: 200, width: 160, height: 40)
        let box = TextBox(frame: frame, text: "Sign here", fontSize: 14, callout: spot)
        let border = Callout.border(of: box)
        let line = try #require(Callout.leader(of: box))
        let middle = CGPoint(x: (line.start.x + line.end.x) / 2, y: (line.start.y + line.end.y) / 2)
        let probes = [CGPoint(x: border.midX, y: border.maxY), middle, CGPoint(x: spot.x + 1, y: spot.y - 1)]
        let renderer = PageRenderer(store: fixture.store)

        let plain = PageObject(pageID: pages[0].id, zKey: "a", payload: .text(TextBox(frame: frame, text: "Sign here", fontSize: 14)),
                               modifiedAt: Date())
        try await fixture.store.saveObject(plain)
        var page = try #require(try await fixture.store.pages(of: pages[0].itemID).first)
        #expect(try dark(try await renderer.renderImage(page, pixelsPerPoint: 2), at: probes, scale: 2) == [false, false, false],
                "a plain box draws no border, leader or arrowhead")

        var called = plain
        called.payload = .text(box)
        try await fixture.store.saveObject(called)
        page = try #require(try await fixture.store.pages(of: pages[0].itemID).first)
        #expect(try dark(try await renderer.renderImage(page, pixelsPerPoint: 2), at: probes, scale: 2) == [true, true, true],
                "the border's bottom edge, the leader's middle and the arrowhead at the spot")
    }
}
