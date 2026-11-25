import Foundation
import Observation
import PaperNestCore
import PaperNestStore

/// Owned by the comments sheet, so a failed save never replaces the draft.
/// A conflict can explicitly save a second comment without overwriting either.
@MainActor @Observable final class PageCommentDraft: Identifiable {
    let id = UUID()
    /// The comment as last saved. A reply saved from the editor moves it on,
    /// so words typed here still save over the comment as it now is.
    private(set) var original: PageObject?
    var text: String
    private(set) var saving = false
    private(set) var canSaveAsNew = false
    var failed = false
    private(set) var errorMessage = ""
    /// Where a new note goes on the page, tapped before it was written; nil
    /// for a comment of the whole page.
    let spot: CommentSpot?
    let pageID: PageID
    private let model: DocumentModel
    private let undoManager: UndoManager?

    init(model: DocumentModel, pageID: PageID, original: PageObject?, undoManager: UndoManager?, spot: CommentSpot? = nil) {
        self.model = model
        self.pageID = pageID
        self.original = original
        self.undoManager = undoManager
        self.spot = original == nil ? spot : nil
        text = original?.commentText ?? ""
    }

    var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var valid: Bool { !cleanText.isEmpty && cleanText.count <= 10_000 }
    /// Shown as a note on the page, or about to be.
    var isPlaced: Bool { (original?.commentSpot ?? spot) != nil }

    /// The comment's replies as last saved, oldest first.
    var replies: [CommentReply] { original?.commentReplies ?? [] }

    /// Words typed here and not yet saved. Place and Move wait for them to be
    /// saved first: the wait can end in Cancel, which must not drop them.
    var hasUnsavedWords: Bool { original != nil && cleanText != original?.commentText }

    /// Waits for a tap on the page to put this saved comment there, or to
    /// move it, keeping its saved words. Whoever shows the editor closes it.
    func beginPlacing() -> Bool {
        guard let original, !hasUnsavedWords, !saving else { return false }
        model.notePlacement = NotePlacement(pageID: pageID, comment: original)
        return true
    }

    /// Adds a reply (nil `reply`), gives one new words, or deletes it with nil
    /// `text`. Nil when saved; otherwise what went wrong, for whoever asked.
    /// The comment's own words typed here and not yet saved are kept.
    func saveReply(_ reply: CommentReply.ID?, text: String?) async -> String? {
        guard let original, !saving else { return L10n.saveFailed }
        saving = true
        defer { saving = false }
        do {
            let saved = try await model.setCommentReply(on: pageID, comment: original, reply: reply, text: text,
                                                        undoManager: undoManager)
            if let saved { self.original = saved }
            return nil
        } catch StoreError.pageObjectsChanged {
            return L10n.commentChanged
        } catch StoreError.pageNotFound {
            return L10n.commentPageUnavailable
        } catch StoreError.invalidComment {
            return L10n.commentReplyLimit
        } catch {
            return L10n.saveFailed
        }
    }

    /// Saves the words. `unpinning` also takes a placed note off the page,
    /// keeping it as a comment of the whole page. Saved as new after a
    /// conflict, a placed note goes where the original was.
    func save(asNew: Bool = false, deleting: Bool = false, unpinning: Bool = false) async -> Bool {
        guard !saving, deleting || valid, !asNew || canSaveAsNew else { return false }
        saving = true
        defer { saving = false }
        let expected = asNew ? nil : original
        do {
            if deleting {
                try await model.setComment(on: pageID, replacing: expected, text: nil, undoManager: undoManager)
            } else if unpinning || expected == nil {
                try await model.setComment(on: pageID, replacing: expected, text: cleanText,
                                           spot: unpinning ? nil : spot ?? original?.commentSpot, undoManager: undoManager)
            } else {
                try await model.setComment(on: pageID, replacing: expected, text: cleanText, undoManager: undoManager)
            }
            canSaveAsNew = false
            return true
        } catch {
            canSaveAsNew = false
            switch error {
            case StoreError.pageObjectsChanged:
                canSaveAsNew = true
                errorMessage = L10n.commentChanged
            case StoreError.pageNotFound: errorMessage = L10n.commentPageUnavailable
            case StoreError.invalidComment: errorMessage = L10n.commentLimit
            default: errorMessage = L10n.saveFailed
            }
            failed = true
            return false
        }
    }
}
