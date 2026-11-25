import Foundation

/// A reply in a comment's thread: one written here, or another app's reply to
/// a note in a PDF that was imported (Acrobat and Preview write replies as
/// notes "in reply to" the first, `/IRT`).
///
/// Replies live in the comment they answer (`PageObject.Payload.comment`), so
/// a thread moves, syncs, is undone and is deleted as one.
public struct CommentReply: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var text: String
    /// Who wrote it, as the file named them. Nil for a reply written here:
    /// PaperNest has no name for the person using it, and does not make one up.
    public var author: String?
    /// When it was written; nil when an imported file gave no date.
    public var date: Date?

    public init(id: String = UUID().uuidString, text: String, author: String? = nil, date: Date? = Date()) {
        self.id = id
        self.text = text
        self.author = author
        self.date = date
    }

    /// The most characters in one reply, as in a comment.
    public static let maximumLength = 10_000
    /// The most replies one comment keeps.
    public static let maximumCount = 200
    /// The most characters in all of a comment's replies together, so a
    /// thread stays well inside what one synced record can carry.
    public static let maximumTotalLength = 90_000

    /// The replies a comment can keep, from untrusted input such as a file:
    /// words trimmed and cut to length, empty ones left out, at most
    /// `maximumCount`, and no more than `maximumTotalLength` in all.
    public static func kept(_ replies: [CommentReply]) -> [CommentReply] {
        var kept: [CommentReply] = []
        var total = 0
        for var reply in replies {
            let text = String(reply.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumLength))
            guard !text.isEmpty else { continue }
            guard kept.count < maximumCount, total + text.count <= maximumTotalLength else { break }
            reply.text = text
            reply.author = reply.author?.trimmingCharacters(in: .whitespacesAndNewlines)
            if reply.author?.isEmpty == true { reply.author = nil }
            total += text.count
            kept.append(reply)
        }
        return kept
    }

    /// Whether `replies` fit what one comment keeps.
    public static func fit(_ replies: [CommentReply]) -> Bool {
        replies.count <= maximumCount && replies.allSatisfy { $0.text.count <= maximumLength }
            && replies.reduce(0) { $0 + $1.text.count } <= maximumTotalLength
    }

    /// A thread as one note's words, for a file whose notes cannot be linked
    /// as replies: each reply after a blank line, after its author's name
    /// when it has one and a dash when it has none. No words of PaperNest's
    /// own, so the file reads the same in every language.
    public static func joined(_ text: String, replies: [CommentReply]) -> String {
        replies.reduce(text) { thread, reply in
            thread + "\n\n" + (reply.author.map { "\($0): " } ?? "— ") + reply.text
        }
    }
}
