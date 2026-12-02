import Foundation
import PaperTackCore

extension LibraryStore {
    /// In-session compare-and-swap token. Only this store can create one.
    public struct PageCommentChange: Sendable {
        public let pageID: PageID
        public let before: PageObject?
        public let after: PageObject?
        public var inverse: Self { .init(pageID: pageID, before: after, after: before) }
        fileprivate init(pageID: PageID, before: PageObject?, after: PageObject?) {
            self.pageID = pageID
            self.before = before
            self.after = after
        }
    }

    /// Nil text deletes an existing comment. Nil expected creates a new one.
    /// Editing keeps the comment where it is: pinned to its spot, or of the
    /// whole page.
    public func setPageComment(on pageID: PageID, replacing expected: PageObject?, text: String?) throws -> PageCommentChange {
        try setPageComment(on: pageID, replacing: expected, text: text, spot: .keep)
    }

    /// The same, pinning the comment to `spot` on the page, or taking it off
    /// the page with nil. Placing a new note, moving one and editing its
    /// words while moving it are all this one change, undone as one.
    public func setPageComment(on pageID: PageID, replacing expected: PageObject?, text: String?,
                               spot: CommentSpot?) throws -> PageCommentChange {
        try setPageComment(on: pageID, replacing: expected, text: text, spot: .set(spot))
    }

    private enum SpotChoice { case keep, set(CommentSpot?) }

    private func setPageComment(on pageID: PageID, replacing expected: PageObject?, text: String?,
                                spot choice: SpotChoice) throws -> PageCommentChange {
        try db.transaction {
            let saved: PageObject?
            if let text {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, clean.count <= 10_000 else { throw StoreError.invalidComment }
                var spot: CommentSpot?
                switch choice {
                case .keep:
                    // New words for a note kept where it is. Its page may have
                    // been given a smaller source since (a replaced scan), so
                    // the spot is brought onto it rather than refusing the
                    // edit; the note is shown there already.
                    if let kept = expected?.commentSpot {
                        guard let page = try page(pageID) else { throw StoreError.pageNotFound }
                        spot = kept.keptOn(page.geometry.sourceSize)
                    }
                case .set(let chosen):
                    // A spot is untrusted input like any other (it can arrive
                    // by sync): finite, and on this page's source.
                    if let chosen {
                        guard let page = try page(pageID), chosen.isValid(in: page.geometry.sourceSize) else {
                            throw StoreError.invalidComment
                        }
                    }
                    spot = chosen
                }
                if var object = expected {
                    // New words or a new spot keep the thread under them.
                    let replies = object.commentReplies
                    object.payload = .comment(clean, spot: spot, replies: replies.isEmpty ? nil : replies)
                    object.modifiedAt = Date()
                    saved = object
                } else {
                    let key = try SortKey.between(try objects(on: pageID).last?.zKey, nil)
                    saved = PageObject(pageID: pageID, zKey: key, payload: .comment(clean, spot: spot), modifiedAt: Date())
                }
            } else {
                guard expected != nil else { throw StoreError.invalidComment }
                saved = nil
            }
            let change = PageCommentChange(pageID: pageID, before: expected, after: saved)
            _ = try applyPageCommentChange(change)
            return change
        }
    }

    /// Adds a reply to `expected` when `reply` is nil, gives the reply with
    /// that id new words, or deletes it when `text` is nil. The comment keeps
    /// its words and its spot. One change, undone as one, and refused if the
    /// comment changed since it was read.
    public func setCommentReply(on pageID: PageID, comment expected: PageObject, reply id: CommentReply.ID?,
                                text: String?) throws -> PageCommentChange {
        try db.transaction {
            guard expected.pageID == pageID, let words = expected.commentText else { throw StoreError.invalidComment }
            var replies = expected.commentReplies
            if let text {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, clean.count <= CommentReply.maximumLength else { throw StoreError.invalidComment }
                if let id {
                    guard let index = replies.firstIndex(where: { $0.id == id }) else { throw StoreError.pageObjectsChanged }
                    replies[index].text = clean
                } else {
                    replies.append(CommentReply(text: clean))
                }
                guard CommentReply.fit(replies) else { throw StoreError.invalidComment }
            } else {
                guard let id else { throw StoreError.invalidComment }
                guard let index = replies.firstIndex(where: { $0.id == id }) else { throw StoreError.pageObjectsChanged }
                replies.remove(at: index)
            }
            var saved = expected
            saved.payload = .comment(words, spot: expected.commentSpot, replies: replies.isEmpty ? nil : replies)
            saved.modifiedAt = Date()
            let change = PageCommentChange(pageID: pageID, before: expected, after: saved)
            _ = try applyPageCommentChange(change)
            return change
        }
    }

    @discardableResult
    public func applyPageCommentChange(_ change: PageCommentChange) throws -> Page {
        try db.transaction {
            guard let page = try page(change.pageID), let parent = try item(page.itemID), !parent.isDeleted else {
                throw StoreError.pageNotFound
            }
            let all = [change.before, change.after].compactMap { $0 }
            guard !all.isEmpty, all.allSatisfy({ $0.pageID == change.pageID && $0.commentText != nil }),
                  Set(all.map(\.id)).count == 1 else { throw StoreError.pageObjectsChanged }
            let id = all[0].id
            let existing = try objects(on: change.pageID).first { $0.id == id }
            guard existing == change.before else { throw StoreError.pageObjectsChanged }
            if change.before == nil {
                guard try db.query("SELECT id FROM page_objects WHERE id = ?", [.text(id.rawValue)], map: { $0.text(0) }).isEmpty else {
                    throw StoreError.pageObjectsChanged
                }
            }
            try persistCommentChange(on: page, saving: change.after, deleting: id)
            return page
        }
    }
}
