import CoreGraphics
import Foundation
import Testing
@testable import PaperNestCore

/// Tape: a straight, opaque strip of highlighter ink that hides what is under
/// it until it is tapped. Stored as ink with a flag, so it moves, erases and
/// undoes like any other stroke.
@Suite struct TapeTests {
    private func tape(_ a: CGPoint, _ b: CGPoint, width: Double = 20) -> InkStroke {
        InkStroke(tool: .highlighter, color: RGBAColor(red: 0.95, green: 0.75, blue: 0.2), width: width,
                  points: [InkPoint(x: a.x, y: a.y), InkPoint(x: b.x, y: b.y)], cap: .flat, isTape: true)
    }

    @Test func anOrdinaryStrokeEncodesExactlyAsBefore() throws {
        let stroke = InkStroke(tool: .highlighter, color: .black, width: 4, points: [InkPoint(x: 1, y: 2)])
        let json = String(decoding: try JSONEncoder().encode(stroke), as: UTF8.self)
        #expect(!json.contains("isTape"))
        #expect(!stroke.drawsAsTape)
    }

    @Test func tapeRoundTrips() throws {
        let strip = tape(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100))
        let back = try JSONDecoder().decode(InkStroke.self, from: JSONEncoder().encode(strip))
        #expect(back == strip)
        #expect(back.drawsAsTape)
    }

    @Test func aTapLandsOnTapeWithinItsWidth() {
        let strip = tape(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), width: 20)
        #expect(Tape.contains(strip, CGPoint(x: 200, y: 100)))
        #expect(Tape.contains(strip, CGPoint(x: 200, y: 109)))
        #expect(!Tape.contains(strip, CGPoint(x: 200, y: 112)), "outside the strip's width")
        #expect(!Tape.contains(strip, CGPoint(x: 320, y: 100)), "past its square end")
        let ordinary = InkStroke(tool: .highlighter, color: .black, width: 20,
                                 points: [InkPoint(x: 100, y: 100), InkPoint(x: 300, y: 100)])
        #expect(!Tape.contains(ordinary, CGPoint(x: 200, y: 100)), "a highlight is not tape")
    }

    @Test func aDiagonalStripIsHitAlongItself() {
        let strip = tape(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100), width: 10)
        #expect(Tape.contains(strip, CGPoint(x: 50, y: 50)))
        #expect(!Tape.contains(strip, CGPoint(x: 90, y: 10)), "inside the bounding box, off the strip")
    }

    @Test func theOutlineIsTheStripsFourCorners() {
        let strip = tape(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), width: 20)
        let outline = Tape.outlines(of: strip)
        #expect(outline.count == 1)
        let corners = Set(outline[0].map { "\(Int($0.x.rounded())),\(Int($0.y.rounded()))" })
        #expect(corners == ["100,90", "300,90", "300,110", "100,110"])
    }
}
