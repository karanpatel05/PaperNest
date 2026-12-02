import Foundation

/// A note a PDF carries — a sticky note another app left on a page — as it is
/// taken in when the file is imported: its words, and where its icon sat, in
/// the page's upright, uncropped source space. It becomes one of PaperTack's
/// own notes there (a comment pinned to `spot`), editable like any other, and
/// the PDF's own copy is no longer drawn (`Page.pdfNotesTakenIn`).
public struct PDFNote: Hashable, Sendable {
    public var text: String
    public var spot: CommentSpot
    /// The notes written in reply to it, oldest first, each with its author
    /// and date as the file gave them: they become the comment's replies.
    public var replies: [CommentReply]

    public init(text: String, spot: CommentSpot, replies: [CommentReply] = []) {
        self.text = text
        self.spot = spot
        self.replies = replies
    }
}
