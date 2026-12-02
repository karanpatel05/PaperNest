import Foundation
import Testing
@testable import PaperTackCore

/// Replies on a comment: stored inside it without disturbing comments saved
/// before replies existed, read by older builds as the comment alone, cut to
/// what one comment keeps when they come from a file, and written out as one
/// note's words where a file cannot link replies.
@Suite struct CommentReplyTests {
    /// The library's own encoder settings (`LibraryStore`).
    private func encoded(_ payload: PageObject.Payload) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(payload), as: UTF8.self)
    }

    private let written = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Byte for byte what a comment was before replies, pinned or not.
    @Test func aCommentWithNoRepliesEncodesAsBefore() throws {
        #expect(try encoded(.comment("Ask about this", spot: nil, replies: nil)) == #"{"comment":{"_0":"Ask about this"}}"#)
        #expect(try encoded(.comment("Sign here", spot: CommentSpot(x: 120, y: 340.5), replies: nil))
            == #"{"comment":{"_0":"Sign here","spot":{"x":120,"y":340.5}}}"#)
        let old = Data(#"{"comment":{"_0":"Ask about this"}}"#.utf8)
        let decoded = try JSONDecoder().decode(PageObject.Payload.self, from: old)
        #expect(decoded == .comment("Ask about this"))
        let object = PageObject(pageID: .make(), zKey: "a", payload: decoded, modifiedAt: written)
        #expect(object.commentReplies.isEmpty)
    }

    @Test func aThreadIsKeptInTheComment() throws {
        let replies = [CommentReply(id: "r1", text: "Agreed, fixed it", author: "Ben", date: written),
                       CommentReply(id: "r2", text: "Thanks", author: nil, date: nil)]
        let thread = PageObject.Payload.comment("Check the total", spot: CommentSpot(x: 10, y: 20), replies: replies)
        let json = try encoded(thread)
        #expect(json.contains(#""replies":[{"author":"Ben","date":800000000,"id":"r1","text":"Agreed, fixed it"},{"id":"r2","text":"Thanks"}]"#),
                "\(json)")
        let back = try JSONDecoder().decode(PageObject.Payload.self, from: Data(json.utf8))
        #expect(back == thread)
        let object = PageObject(pageID: .make(), zKey: "a", payload: back, modifiedAt: written)
        #expect(object.commentText == "Check the total" && object.commentSpot == CommentSpot(x: 10, y: 20))
        #expect(object.commentReplies == replies)
    }

    /// The payload as a build from before replies declares it: it reads a
    /// thread as the comment alone, where it was pinned.
    private enum BeforeReplies: Codable, Equatable {
        case ink(InkStroke)
        case text(TextBox)
        case image(PlacedImage)
        case comment(String, spot: CommentSpot? = nil)
    }

    @Test func aBuildFromBeforeRepliesReadsTheComment() throws {
        let json = try encoded(.comment("Sign here", spot: CommentSpot(x: 1, y: 2),
                                        replies: [CommentReply(text: "Done", date: written)]))
        #expect(try JSONDecoder().decode(BeforeReplies.self, from: Data(json.utf8))
            == .comment("Sign here", spot: CommentSpot(x: 1, y: 2)))
    }

    @Test func onlyCommentsHaveReplies() {
        let box = PageObject(pageID: .make(), zKey: "a",
                             payload: .text(TextBox(frame: .zero, text: "Typed", fontSize: 12, color: .black)),
                             modifiedAt: written)
        #expect(box.commentReplies.isEmpty)
    }

    /// What a file hands over is cut to what one comment keeps.
    @Test func repliesFromAFileAreCutToWhatACommentKeeps() {
        let long = String(repeating: "a", count: CommentReply.maximumLength + 50)
        let kept = CommentReply.kept([
            CommentReply(text: "  Agreed  ", author: "  Ben ", date: nil),
            CommentReply(text: "   ", author: "Nobody"),
            CommentReply(text: long, author: "   "),
        ])
        #expect(kept.map(\.text) == ["Agreed", String(repeating: "a", count: CommentReply.maximumLength)])
        #expect(kept.map(\.author) == ["Ben", nil], "a blank author is no author")

        let many = (0..<(CommentReply.maximumCount + 20)).map { CommentReply(text: "Reply \($0)") }
        #expect(CommentReply.kept(many).count == CommentReply.maximumCount)
        let large = (0..<20).map { _ in CommentReply(text: String(repeating: "b", count: CommentReply.maximumLength)) }
        let total = CommentReply.kept(large).reduce(0) { $0 + $1.text.count }
        #expect(total <= CommentReply.maximumTotalLength && total > CommentReply.maximumTotalLength - CommentReply.maximumLength)
    }

    @Test func aThreadFitsOnlyWithinTheLimits() {
        #expect(CommentReply.fit([CommentReply(text: "Fine")]))
        #expect(!CommentReply.fit([CommentReply(text: String(repeating: "c", count: CommentReply.maximumLength + 1))]))
        #expect(!CommentReply.fit((0...CommentReply.maximumCount).map { CommentReply(text: "\($0)") }))
        #expect(!CommentReply.fit((0..<10).map { _ in CommentReply(text: String(repeating: "d", count: CommentReply.maximumLength)) }))
    }

    /// One note's words for a file: each reply after a blank line, with its
    /// author's name or a dash, and no words of PaperTack's own.
    @Test func aThreadReadsAsOneNote() {
        let replies = [CommentReply(text: "Agreed, fixed it", author: "Ben"), CommentReply(text: "Thanks", author: nil)]
        #expect(CommentReply.joined("Check the total", replies: replies) == "Check the total\n\nBen: Agreed, fixed it\n\n— Thanks")
        #expect(CommentReply.joined("Alone", replies: []) == "Alone")
    }
}
