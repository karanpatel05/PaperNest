import CoreGraphics
import Foundation
import ImageIO
import Testing
import PaperNestCore
import PaperNestExport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestRender

/// A filled shape drawn: its inside in its fill under its outline, as the
/// page shows it and as it is exported; and its inside alone on a page drawn
/// without its ink, under the iPad's PencilKit canvas.
@Suite struct ShapeFillRenderTests {
    private let red = RGBAColor(red: 0.9, green: 0.1, blue: 0.1)

    /// The colour at a point of a page picture drawn at one pixel a point.
    private func pixel(_ image: CGImage, _ point: CGPoint) throws -> (r: Int, g: Int, b: Int) {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: image.width * 4, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        let at = (Int(point.y) * image.width + Int(point.x)) * 4
        return (Int(pixels[at]), Int(pixels[at + 1]), Int(pixels[at + 2]))
    }

    private func shape(_ fill: RGBAColor?, on page: Page) throws -> PageObject {
        let stroke = try ShapeAnnotation.rectangle.stroke(from: CGPoint(x: 0.2, y: 0.2), to: CGPoint(x: 0.6, y: 0.5),
                                                          geometry: page.geometry, color: red, width: 4, fill: fill)
        return PageObject(pageID: page.id, zKey: "a", payload: .ink(stroke), modifiedAt: Date())
    }

    @Test func aFilledShapeIsDrawnInsideAndOut() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF([" "], size: CGSize(width: 600, height: 800))
        let renderer = PageRenderer(store: fixture.store)
        let inside = CGPoint(x: 240, y: 280), edge = CGPoint(x: 120, y: 280)

        // An outline: the inside stays paper.
        try await fixture.store.saveObject(try shape(nil, on: pages[0]))
        var page = try #require(try await fixture.store.pages(of: pages[0].itemID).first)
        let outline = try await renderer.renderImage(page, pixelsPerPoint: 1)
        let paper = try pixel(outline, inside)
        #expect(paper.r > 240 && paper.g > 240 && paper.b > 240, "an outline is not filled: \(paper)")

        // Solid: the inside in the fill.
        var solid = try shape(red, on: page)
        solid.id = try #require(try await fixture.store.objects(on: page.id).first).id
        try await fixture.store.saveObject(solid)
        page = try #require(try await fixture.store.pages(of: pages[0].itemID).first)
        let filled = try pixel(try await renderer.renderImage(page, pixelsPerPoint: 1), inside)
        #expect(filled.r > 200 && filled.g < 60 && filled.b < 60, "a solid fill: \(filled)")

        // Light: the colour see-through over the paper.
        var light = solid
        guard case .ink(var stroke) = light.payload else { Issue.record("not ink"); return }
        stroke.fill = RGBAColor(red: red.red, green: red.green, blue: red.blue, alpha: 0.25)
        light.payload = .ink(stroke)
        try await fixture.store.saveObject(light)
        page = try #require(try await fixture.store.pages(of: pages[0].itemID).first)
        let tinted = try pixel(try await renderer.renderImage(page, pixelsPerPoint: 1), inside)
        #expect(tinted.r > 230 && tinted.g > 150 && tinted.g < 230, "a light fill: \(tinted)")

        // Without its ink, under PencilKit: the inside, not the outline.
        let bare = try await renderer.renderImage(page, pixelsPerPoint: 1, includingInk: false)
        let underCanvas = try pixel(bare, inside), border = try pixel(bare, edge)
        #expect(underCanvas == tinted, "the inside is drawn under the canvas: \(underCanvas)")
        #expect(border.g > 150, "the outline is the canvas's to draw: \(border)")
    }

    @Test func aFilledShapeIsExportedFilled() async throws {
        let fixture = try ExportFixture()
        let (item, pages) = try await fixture.importPDF([" "], size: CGSize(width: 600, height: 800))
        try await fixture.store.saveObject(try shape(red, on: pages[0]))
        let refreshed = try await fixture.store.pages(of: item.id)
        let output = try await fixture.exporter.export(itemName: "Shape", pages: refreshed,
                                                       options: ExportOptions(format: .png, imageDPI: 72))
        defer { output.removeTemporaryFiles() }
        let source = try #require(CGImageSourceCreateWithURL(output.files[0] as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let inside = try pixel(image, CGPoint(x: 240, y: 280))
        #expect(inside.r > 200 && inside.g < 60, "exported filled: \(inside)")
    }
}
