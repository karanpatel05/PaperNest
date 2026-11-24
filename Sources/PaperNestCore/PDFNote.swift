import Foundation

/// A note a PDF carries — a sticky note another app left on a page — as it is
/// taken in when the file is imported: its words, and where its icon sat, in
/// the page's upright, uncropped source space. It becomes one of PaperNest's
/// own notes there (a comment pinned to `spot`), editable like any other, and
/// the PDF's own copy is no longer drawn (`Page.pdfNotesTakenIn`).
public struct PDFNote: Hashable, Sendable {
    public var text: String
    public var spot: CommentSpot

    public init(text: String, spot: CommentSpot) {
        self.text = text
        self.spot = spot
    }
}
