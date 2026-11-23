import CoreGraphics
import Foundation
import Testing
@testable import PaperNestCore

/// A comment pinned to a spot: stored without disturbing comments saved
/// before spots existed, read by older builds as a comment of the whole page,
/// and placed on the page as shown through `PageGeometry`.
@Suite struct CommentSpotTests {
    /// The library's own encoder settings (`LibraryStore`).
    private func encoded(_ payload: PageObject.Payload) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(payload), as: UTF8.self)
    }

    /// Byte for byte what every comment was before spots: nothing in the
    /// library, nothing synced, needs rewriting.
    @Test func aCommentWithNoSpotEncodesAsBefore() throws {
        #expect(try encoded(.comment("Ask about this")) == #"{"comment":{"_0":"Ask about this"}}"#)
        #expect(try encoded(.comment("Ask about this", spot: nil)) == #"{"comment":{"_0":"Ask about this"}}"#)
        let old = Data(#"{"comment":{"_0":"Ask about this"}}"#.utf8)
        #expect(try JSONDecoder().decode(PageObject.Payload.self, from: old) == .comment("Ask about this"))
    }

    @Test func aPinnedCommentKeepsItsSpot() throws {
        let pinned = PageObject.Payload.comment("Sign here", spot: CommentSpot(x: 120, y: 340.5))
        let json = try encoded(pinned)
        #expect(json == #"{"comment":{"_0":"Sign here","spot":{"x":120,"y":340.5}}}"#)
        #expect(try JSONDecoder().decode(PageObject.Payload.self, from: Data(json.utf8)) == pinned)
    }

    /// The payload as a build from before spots declares it: it reads a
    /// pinned comment as the same words for the whole page.
    private enum BeforeSpots: Codable, Equatable {
        case ink(InkStroke)
        case text(TextBox)
        case image(PlacedImage)
        case comment(String)
    }

    @Test func aBuildFromBeforeSpotsReadsTheWords() throws {
        let json = try encoded(.comment("Sign here", spot: CommentSpot(x: 120, y: 340)))
        #expect(try JSONDecoder().decode(BeforeSpots.self, from: Data(json.utf8)) == .comment("Sign here"))
    }

    @Test func theSpotIsReadBack() {
        let page = PageID.make()
        let pinned = PageObject(pageID: page, zKey: "a", payload: .comment("Here", spot: CommentSpot(x: 1, y: 2)), modifiedAt: Date())
        let loose = PageObject(pageID: page, zKey: "b", payload: .comment("Page"), modifiedAt: Date())
        #expect(pinned.commentSpot == CommentSpot(x: 1, y: 2) && pinned.commentText == "Here")
        #expect(loose.commentSpot == nil && loose.commentText == "Page")
    }

    @Test(arguments: [(-1.0, 10.0, false), (10, -0.5, false), (601, 10, false), (10, 801, false),
                      (Double.nan, 10, false), (Double.infinity, 10, false), (0, 0, true), (600, 800, true), (300, 400, true)])
    func onlyASpotOnThePageIsStored(x: Double, y: Double, valid: Bool) {
        #expect(CommentSpot(x: x, y: y).isValid(in: CGSize(width: 600, height: 800)) == valid)
    }

    @Test func aSpotIsBroughtOntoASmallerSource() {
        let size = CGSize(width: 600, height: 800)
        #expect(CommentSpot(x: 900, y: 50).keptOn(size) == CommentSpot(x: 600, y: 50))
        #expect(CommentSpot(x: -3, y: 1_000).keptOn(size) == CommentSpot(x: 0, y: 800))
        #expect(CommentSpot(x: 10, y: 20).keptOn(size) == CommentSpot(x: 10, y: 20))
        #expect(CommentSpot(x: .nan, y: 20).keptOn(size) == nil)
    }

    /// Through the page's own geometry: turned and cropped, the note sits
    /// where the reader sees the spot, and a spot cropped away is kept on the
    /// page.
    @Test func placedThroughThePagesGeometry() {
        let source = CGSize(width: 600, height: 800)
        let upright = PageGeometry(sourceSize: source)
        #expect(CommentSpot(x: 100, y: 50).pagePoint(in: upright) == CGPoint(x: 100, y: 50))

        let turned = PageGeometry(sourceSize: source, rotation: .clockwise90)
        // A clockwise quarter turn: the source's top-left corner goes to the
        // page's top-right.
        #expect(CommentSpot(x: 0, y: 0).pagePoint(in: turned) == CGPoint(x: 800, y: 0))

        let cropped = PageGeometry(sourceSize: source, crop: NormalizedRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        #expect(CommentSpot(x: 450, y: 600).pagePoint(in: cropped) == CGPoint(x: 150, y: 200))
        #expect(CommentSpot(x: 10, y: 10).pagePoint(in: cropped) == CGPoint(x: 0, y: 0), "kept on the page")

        for geometry in [upright, turned, cropped] {
            let spot = CommentSpot.at(pagePoint: CGPoint(x: 120, y: 90), in: geometry)
            #expect(spot.isValid(in: source))
            let back = spot.pagePoint(in: geometry)
            #expect(abs(back.x - 120) < 0.001 && abs(back.y - 90) < 0.001)
        }
        let outside = CommentSpot.at(pagePoint: CGPoint(x: -40, y: 5_000), in: upright)
        #expect(outside == CommentSpot(x: 0, y: 800))
    }
}
