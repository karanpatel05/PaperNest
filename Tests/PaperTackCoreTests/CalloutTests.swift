import CoreGraphics
import Foundation
import Testing
@testable import PaperTackCore

/// A callout: a text box with a line to the spot it is about. Stored without
/// disturbing other boxes, drawn from its border to the spot, placed beside
/// the spot with room on the page, and moved, scaled and copied with its spot.
@Suite struct CalloutTests {
    private let page = PageID(rawValue: "page")

    private func encoded(_ box: TextBox) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(box), as: UTF8.self)
    }

    private func callout(_ frame: CGRect = CGRect(x: 100, y: 100, width: 100, height: 40),
                         pointingAt spot: CGPoint = CGPoint(x: 50, y: 300)) -> TextBox {
        TextBox(frame: frame, text: "Check this", fontSize: 14, callout: spot)
    }

    @Test func aBoxThatIsNotACalloutEncodesAsBefore() throws {
        let plain = TextBox(frame: CGRect(x: 1, y: 2, width: 3, height: 4), text: "Hi")
        #expect(!(try encoded(plain)).contains("callout"))
        let json = try encoded(callout())
        #expect(json.contains(#""callout":[50,300]"#), "\(json)")
        #expect(try JSONDecoder().decode(TextBox.self, from: Data(json.utf8)) == callout())
        let old = Data(#"{"alignment":"leading","color":{"alpha":1,"blue":0,"green":0,"red":0},"fontSize":14,"frame":[[1,2],[3,4]],"text":"Hi"}"#.utf8)
        #expect(try JSONDecoder().decode(TextBox.self, from: old).callout == nil)
    }

    @Test func theLeaderRunsFromTheBorderToTheSpot() throws {
        let box = callout()
        let border = Callout.border(of: box)
        #expect(border == CGRect(x: 97, y: 97, width: 106, height: 46))
        let line = try #require(Callout.leader(of: box))
        #expect(line.start == CGPoint(x: 97, y: 143), "the border's nearest point")
        #expect(line.end == CGPoint(x: 50, y: 300))
        let head = try #require(Callout.arrowhead(of: box))
        #expect(head[0] == line.end, "the arrowhead's tip is the spot")
        #expect(head.dropFirst().allSatisfy { hypot($0.x - 50, $0.y - 300) <= Callout.arrowLength(of: box) * 1.2 })
    }

    @Test func aSpotInsideTheBoxHasNoLine() {
        let box = callout(pointingAt: CGPoint(x: 150, y: 120))
        #expect(Callout.leader(of: box) == nil && Callout.arrowhead(of: box) == nil)
    }

    @Test func whatIsDrawnReachesTheSpot() {
        let bounds = Callout.drawnBounds(of: callout())
        #expect(bounds.contains(CGPoint(x: 50, y: 300)) && bounds.contains(Callout.border(of: callout())))
        let plain = TextBox(frame: CGRect(x: 100, y: 100, width: 100, height: 40), text: "Plain")
        #expect(Callout.drawnBounds(of: plain) == plain.frame)
        let object = PageObject(pageID: page, zKey: "a", payload: .text(callout()), modifiedAt: Date())
        #expect(object.drawnSourceBounds?.contains(CGPoint(x: 50, y: 300)) == true, "the lasso finds the arrow too")
    }

    @Test func aNewCalloutsWordsGoBesideTheSpotWithRoom() {
        let size = CGSize(width: 200, height: 60), sheet = CGSize(width: 612, height: 792)
        let middle = Callout.frame(pointingAt: CGPoint(x: 200, y: 400), size: size, page: sheet)
        #expect(middle.minX > 200 && middle.maxY < 400, "above and to the right: \(middle)")
        let right = Callout.frame(pointingAt: CGPoint(x: 560, y: 400), size: size, page: sheet)
        #expect(right.maxX < 560, "to the left near the right edge: \(right)")
        let top = Callout.frame(pointingAt: CGPoint(x: 200, y: 20), size: size, page: sheet)
        #expect(top.minY > 20, "below near the top: \(top)")
        for spot in [CGPoint(x: 0, y: 0), CGPoint(x: 612, y: 792), CGPoint(x: 600, y: 10)] {
            let frame = Callout.frame(pointingAt: spot, size: size, page: sheet)
            #expect(CGRect(origin: .zero, size: sheet).contains(frame), "\(spot): \(frame)")
        }
    }

    @Test func theLassoMovesAndScalesTheSpotWithItsBox() throws {
        let geometry = PageGeometry(sourceSize: CGSize(width: 600, height: 800))
        let object = PageObject(pageID: page, zKey: "a", payload: .text(callout()), modifiedAt: Date())
        let moved = try SelectionEdits.transformed([object], by: CGAffineTransform(translationX: 20, y: 30), in: geometry)
        guard case .text(let box) = moved[0].payload else { Issue.record("not text"); return }
        #expect(box.callout == CGPoint(x: 70, y: 330) && box.frame.origin == CGPoint(x: 120, y: 130))
        // One and a half times, about the box's corner: the spot too. (Twice
        // would carry the arrow off the page, and the lasso holds it back.)
        let scaled = try SelectionEdits.scaled([object], by: 1.5, about: CGPoint(x: 100, y: 100), in: geometry)
        guard case .text(let big) = scaled[0].payload, let spot = big.callout else { Issue.record("not text"); return }
        #expect(abs(spot.x - 25) < 0.001 && abs(spot.y - 400) < 0.001, "\(spot)")
    }

    @Test func aCopyKeepsTheSpotBesideItsBox() throws {
        let geometry = PageGeometry(sourceSize: CGSize(width: 600, height: 800))
        let object = PageObject(pageID: page, zKey: "a", payload: .text(callout()), modifiedAt: Date())
        let copy = try SelectionEdits.copies(of: [object], from: geometry, onto: geometry, pageID: page,
                                             shiftedBy: CGPoint(x: 20, y: 20))
        guard case .text(let box) = copy[0].payload, let spot = box.callout else { Issue.record("no callout"); return }
        #expect(abs((spot.x - box.frame.midX) - (50 - 150)) < 0.001 && abs((spot.y - box.frame.midY) - (300 - 120)) < 0.001)
    }
}
