import CoreGraphics
import Foundation
import Testing
@testable import PaperTackCore

/// A shape's fill: stored only on a filled shape, so every other stroke
/// encodes as it did; given only to shapes with an inside.
@Suite struct ShapeFillTests {
    private let geometry = PageGeometry(sourceSize: CGSize(width: 600, height: 800))
    private let blue = RGBAColor(red: 0.1, green: 0.3, blue: 0.9)
    private let tint = RGBAColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 0.25)

    private func encoded(_ stroke: InkStroke) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(stroke), as: UTF8.self)
    }

    @Test func aStrokeWithoutAFillEncodesAsBefore() throws {
        let plain = InkStroke(tool: .pen, color: blue, width: 2, points: [InkPoint(x: 1, y: 2), InkPoint(x: 3, y: 4)])
        #expect(!(try encoded(plain)).contains("fill"))
        var filled = plain
        filled.fill = tint
        let json = try encoded(filled)
        #expect(json.contains("\"fill\""), "\(json)")
        #expect(try JSONDecoder().decode(InkStroke.self, from: Data(json.utf8)) == filled)
        let old = Data(#"{"color":{"alpha":1,"blue":0.9,"green":0.3,"red":0.1},"points":[{"time":0,"widthScale":1,"x":1,"y":2}],"tool":"pen","width":2}"#.utf8)
        #expect(try JSONDecoder().decode(InkStroke.self, from: old).fill == nil, "a stroke saved before fills has none")
    }

    @Test func onlyAShapeWithAnInsideIsFilled() throws {
        for kind in ShapeAnnotation.library {
            let stroke = try kind.stroke(from: CGPoint(x: 0.2, y: 0.2), to: CGPoint(x: 0.6, y: 0.5), geometry: geometry,
                                         color: blue, width: 2, fill: tint)
            #expect((stroke.fill != nil) == kind.isClosed, "\(kind)")
            if kind.isClosed { #expect(stroke.fill == tint) }
        }
        let none = try ShapeAnnotation.rectangle.stroke(from: CGPoint(x: 0.2, y: 0.2), to: CGPoint(x: 0.6, y: 0.5),
                                                        geometry: geometry, color: blue, width: 2)
        #expect(none.fill == nil, "no fill asked for")
        let clear = try ShapeAnnotation.rectangle.stroke(from: CGPoint(x: 0.2, y: 0.2), to: CGPoint(x: 0.6, y: 0.5),
                                                         geometry: geometry, color: blue, width: 2,
                                                         fill: RGBAColor(red: 1, green: 0, blue: 0, alpha: 0))
        #expect(clear.fill == nil, "a fill that shows nothing is no fill")
    }
}
