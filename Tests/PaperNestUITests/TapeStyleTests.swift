import CoreGraphics
import Foundation
import Testing
import PaperNestCore
@testable import PaperNestUI

/// The highlighter's Tape style: what a drag with it saves.
@Suite struct TapeStyleTests {
    @Test func aDragWithTapeSavesAStraightOpaqueStrip() throws {
        var settings = EditorToolSettings()
        settings.highlighterStyle = .tape
        let style = settings.drawingStyle(for: .highlighter)
        #expect(style.isTape && style.straightens && style.cap == .flat)
        let samples = (0..<20).map { PenSample(x: 100 + Double($0) * 10, y: 200 + Double($0 % 3), time: Double($0) * 0.02) }
        let stroke = try #require(style.stroke(from: samples, endTime: 0.5, grip: 3, tool: .highlighter,
                                               color: RGBAColor(red: 0.9, green: 0.7, blue: 0.2, alpha: 0.6), width: 24))
        #expect(stroke.drawsAsTape)
        #expect(stroke.color.alpha == 1, "tape is there to hide; it is never see-through")
        #expect(stroke.cap == .flat)
        #expect(stroke.points.count == 2, "tape is laid straight from end to end")
    }

    @Test func otherHighlighterStylesAndThePenAreNotTape() throws {
        var settings = EditorToolSettings()
        for style in HighlighterStyle.allCases where style != .tape {
            settings.highlighterStyle = style
            #expect(!settings.drawingStyle(for: .highlighter).isTape, "\(style)")
        }
        settings.highlighterStyle = .tape
        let pen = settings.drawingStyle(for: .pen)
        let samples = [PenSample(x: 0, y: 0, time: 0), PenSample(x: 50, y: 10, time: 0.1)]
        let stroke = try #require(pen.stroke(from: samples, endTime: 0.2, grip: 3, tool: .pen, color: .black, width: 2))
        #expect(!stroke.drawsAsTape, "the pen never lays tape, whatever the highlighter is set to")
    }
}
