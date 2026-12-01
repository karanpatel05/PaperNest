import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
@testable import PaperNestUI

/// A recording played with the notes: which ink is written by a moment of
/// it, where in it a stroke began, and which stroke a tap is on.
@Suite struct RecordingReplayTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var recording: Recording {
        Recording(id: .make(), itemID: .make(), assetID: AssetID(sha256: String(repeating: "a", count: 64)),
                  name: "Recording 1", duration: 10, createdAt: start)
    }

    /// A horizontal stroke at `y`, saved `seconds` after the recording began,
    /// its points taking `drawing` seconds.
    private func stroke(y: Double, savedAfter seconds: TimeInterval, drawing: Double = 0.4, width: Double = 2) -> PageObject {
        let ink = InkStroke(tool: .pen, color: .black, width: width,
                            points: [InkPoint(x: 100, y: y, time: 0), InkPoint(x: 300, y: y, time: drawing)])
        return PageObject(pageID: .make(), zKey: "a", payload: .ink(ink), modifiedAt: start.addingTimeInterval(seconds))
    }

    @Test func inkSavedByTheMomentPlayingIsWritten() {
        let early = stroke(y: 100, savedAfter: 2)
        #expect(ReplayTiming.isWritten(early, by: start.addingTimeInterval(2)))
        #expect(!ReplayTiming.isWritten(early, by: start.addingTimeInterval(1.9)))
        let before = stroke(y: 100, savedAfter: -60)
        #expect(ReplayTiming.isWritten(before, by: start), "ink from before the recording is there from its start")
    }

    @Test func aStrokeBeganItsOwnDrawingTimeBeforeItWasSaved() {
        let offset = ReplayTiming.offset(of: stroke(y: 100, savedAfter: 5, drawing: 0.4), in: recording)
        #expect(offset.map { abs($0 - 4.6) < 1e-9 } == true, "\(String(describing: offset))")
        #expect(ReplayTiming.offset(of: stroke(y: 100, savedAfter: 0.2, drawing: 0.4), in: recording) == 0,
                "begun just before the start: from the start")
        #expect(ReplayTiming.offset(of: stroke(y: 100, savedAfter: -1), in: recording) == nil, "written before it")
        #expect(ReplayTiming.offset(of: stroke(y: 100, savedAfter: 11, drawing: 0.4), in: recording) == nil, "written after it")
        let text = PageObject(pageID: .make(), zKey: "b", payload: .text(TextBox(frame: .zero, text: "Hi")), modifiedAt: start)
        #expect(ReplayTiming.offset(of: text, in: recording) == nil, "only ink")
    }

    @Test func aTapFindsTheNearestStrokeWrittenDuringTheRecording() {
        let top = stroke(y: 100, savedAfter: 2)
        let middle = stroke(y: 130, savedAfter: 6)
        let old = stroke(y: 300, savedAfter: -30)
        let objects = [top, middle, old]
        #expect(ReplayTiming.stroke(at: CGPoint(x: 200, y: 104), in: objects, recording: recording)?.id == top.id)
        #expect(ReplayTiming.stroke(at: CGPoint(x: 200, y: 122), in: objects, recording: recording)?.id == middle.id,
                "the nearer of two within reach")
        #expect(ReplayTiming.stroke(at: CGPoint(x: 200, y: 300), in: objects, recording: recording) == nil,
                "ink from before the recording does not move it")
        #expect(ReplayTiming.stroke(at: CGPoint(x: 200, y: 200), in: objects, recording: recording) == nil, "nothing near")
        #expect(ReplayTiming.distance(from: CGPoint(x: 200, y: 110), to: CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)) == 10,
                "to the line between the points, not only to the points")
    }
}
