import Foundation
import PaperNestCore

/// The page a document or notebook was last read at (schema v23), so it opens
/// there again.
///
/// **Not synced, by decision,** like playback positions and bookmarks: no
/// trigger queues a row and iCloud never hears of it. Where a document was
/// left on one device is that device's; `docs/ARCHITECTURE.md` says so under
/// "Sync".
///
/// **Reading is not editing.** Neither call moves the item's modified date or
/// revision: turning a page does not move a document to the top of Recent.
extension LibraryStore {
    /// The page the item was last read at, if it is still one of its pages
    /// (not one deleted, which stays until the next launch).
    public func readingPosition(of itemID: ItemID) throws -> PageID? {
        try db.query("""
            SELECT r.page_id FROM reading_positions r
            JOIN pages p ON p.id = r.page_id AND p.item_id = r.item_id AND p.deleted_at IS NULL
            WHERE r.item_id = ?
            """, [.text(itemID.rawValue)]) { PageID(rawValue: $0.text(0)) }.first
    }

    /// Remembers the page the item was left at; nil forgets it. A document or
    /// notebook in the library only, and one of its own pages: anything else
    /// is refused.
    public func setReadingPosition(_ pageID: PageID?, of itemID: ItemID) throws {
        try db.transaction {
            guard let item = try item(itemID), !item.isDeleted, item.kind != .file else {
                throw StoreError.itemNotFound
            }
            guard let pageID else {
                try db.run("DELETE FROM reading_positions WHERE item_id = ?", [.text(itemID.rawValue)])
                return
            }
            let owned = try db.query("SELECT 1 FROM pages WHERE id = ? AND item_id = ? AND deleted_at IS NULL",
                                     [.text(pageID.rawValue), .text(itemID.rawValue)]) { $0.int64(0) }
            guard !owned.isEmpty else { throw StoreError.pageNotFound }
            try db.run("""
                INSERT INTO reading_positions (item_id, page_id, modified_at) VALUES (?, ?, ?)
                ON CONFLICT(item_id) DO UPDATE SET page_id = excluded.page_id, modified_at = excluded.modified_at
                """, [.text(itemID.rawValue), .text(pageID.rawValue), .date(now())])
        }
    }
}
