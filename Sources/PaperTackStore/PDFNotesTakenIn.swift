import Foundation
import PaperTackCore

/// What `pages.pdf_notes_taken_in` holds. `Page.pdfNotesTakenIn` is true for
/// `takenIn` alone: a page whose notes were given back draws the file's notes
/// like one whose notes were never taken in, but says so when it syncs, so
/// every device draws them again.
enum PDFNotesState: Int64 {
    /// Imported before notes were taken in, or new paper: the file draws them.
    case leftToFile = 0
    /// PaperTack's own notes now; the file's copies are not drawn.
    case takenIn = 1
    /// Taken in, then given back by an undo.
    case givenBack = 2

    /// From the synced page field: absent, 1, or anything else as a no.
    init(field: Int64?) {
        switch field {
        case nil: self = .leftToFile
        case 1: self = .takenIn
        default: self = .givenBack
        }
    }
}

extension LibraryStore {
    /// Queues `key` to be sent, but only while sync is on and not applying a
    /// remote change — the same condition the sync triggers check. For a
    /// change to something the triggers do not watch, such as whether a
    /// page's PDF notes were taken in (`Page.pdfNotesTakenIn`).
    func syncEnqueueIfOn(_ key: SyncRecordKey, parent: String?) throws {
        let active = try db.query("SELECT enabled = 1 AND applying_remote = 0 FROM sync_control") { $0.bool(0) }.first ?? false
        guard active else { return }
        try syncEnqueue(key, change: "save", parent: parent)
    }

    // MARK: - Documents imported before notes were taken in

    /// The notes read from one page's file, and the paper they were read
    /// from: they are taken in only while the page still shows it.
    public struct PDFNotesFound: Sendable, Equatable {
        public let pageID: PageID
        public let asset: AssetID
        public let index: Int
        public let notes: [PDFNote]

        public init(pageID: PageID, asset: AssetID, index: Int, notes: [PDFNote]) {
            self.pageID = pageID
            self.asset = asset
            self.index = index
            self.notes = notes
        }
    }

    /// One taking-in of a document's notes, as made: undone and redone as one.
    public struct PDFNotesTakeIn: Sendable, Equatable {
        public let itemID: ItemID
        /// The pages whose notes were taken in, in the order found.
        public let pages: [PageID]
        /// The notes made, page by page in that order.
        public let comments: [PageObject]

        public init(itemID: ItemID, pages: [PageID], comments: [PageObject]) {
            self.itemID = itemID
            self.pages = pages
            self.comments = comments
        }
    }

    /// Takes in the notes read from each page's file, for the pages of
    /// `itemID` that still show the paper they were read from and whose notes
    /// are not already taken in; every other entry is passed over. Each note
    /// becomes a comment pinned where its icon sat, and the page stops
    /// drawing the file's copies, in one write. A page none of whose notes
    /// could be kept is left as it is. The page's revision does not move:
    /// its paper and marks are unchanged.
    public func takeInPDFNotes(_ found: [PDFNotesFound], in itemID: ItemID) throws -> PDFNotesTakeIn {
        try db.transaction {
            guard let item = try item(itemID), !item.isDeleted else { throw StoreError.pageNotFound }
            let timestamp = now()
            var pages: [PageID] = []
            var comments: [PageObject] = []
            for entry in found where !pages.contains(entry.pageID) {
                guard let page = try page(entry.pageID), page.itemID == itemID, !page.pdfNotesTakenIn,
                      case .pdfPage(let asset, let index) = page.content, asset == entry.asset, index == entry.index else { continue }
                let made = try insertTakenInNotes(entry.notes, on: page, at: timestamp)
                guard !made.isEmpty else { continue }
                try setPDFNotesState(.takenIn, of: page)
                pages.append(page.id)
                comments += made
            }
            if !pages.isEmpty { try touchItem(itemID, at: timestamp) }
            return PDFNotesTakeIn(itemID: itemID, pages: pages, comments: comments)
        }
    }

    /// Undoes `change`: its notes are removed and each page draws the file's
    /// notes again. Refused, changing nothing, unless every note is exactly
    /// as it was made and every page still has its notes taken in.
    public func revertPDFNotesTakeIn(_ change: PDFNotesTakeIn) throws {
        try db.transaction {
            let pages = try pagesOf(change)
            for page in pages { guard page.pdfNotesTakenIn else { throw StoreError.pageObjectsChanged } }
            for (pageID, made) in Dictionary(grouping: change.comments, by: \.pageID) {
                let existing = Dictionary(uniqueKeysWithValues: try objects(on: pageID).map { ($0.id, $0) })
                guard made.allSatisfy({ existing[$0.id] == $0 }) else { throw StoreError.pageObjectsChanged }
            }
            for comment in change.comments {
                try db.run("DELETE FROM page_objects WHERE id = ? AND page_id = ?",
                           [.text(comment.id.rawValue), .text(comment.pageID.rawValue)])
            }
            for page in pages { try setPDFNotesState(.givenBack, of: page) }
            try touchItem(change.itemID, at: now())
        }
    }

    /// Redoes `change`: the same notes, under the same identities. Refused,
    /// changing nothing, if a page has its notes taken in again since, or
    /// any of the notes exists.
    public func reapplyPDFNotesTakeIn(_ change: PDFNotesTakeIn) throws {
        try db.transaction {
            let pages = try pagesOf(change)
            for page in pages { guard !page.pdfNotesTakenIn else { throw StoreError.pageObjectsChanged } }
            for comment in change.comments {
                guard change.pages.contains(comment.pageID), comment.commentText != nil,
                      try db.query("SELECT id FROM page_objects WHERE id = ?", [.text(comment.id.rawValue)], map: { $0.text(0) }).isEmpty
                else { throw StoreError.pageObjectsChanged }
            }
            for comment in change.comments { try upsertObjectRow(comment) }
            for page in pages { try setPDFNotesState(.takenIn, of: page) }
            try touchItem(change.itemID, at: now())
        }
    }

    /// The pages of `change`, each still in its document, which is not deleted.
    private func pagesOf(_ change: PDFNotesTakeIn) throws -> [Page] {
        guard let item = try item(change.itemID), !item.isDeleted else { throw StoreError.pageNotFound }
        return try change.pages.map { id in
            guard let page = try page(id), page.itemID == change.itemID else { throw StoreError.pageNotFound }
            return page
        }
    }

    private func setPDFNotesState(_ state: PDFNotesState, of page: Page) throws {
        try db.run("UPDATE pages SET pdf_notes_taken_in = ? WHERE id = ?", [.int(state.rawValue), .text(page.id.rawValue)])
        try syncEnqueueIfOn(SyncRecordKey(.page, page.id.rawValue), parent: page.itemID.rawValue)
    }
}
