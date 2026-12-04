import Foundation
import PaperTackCore

/// Documents and notebooks left read only (schema v31), so they open read
/// only again until someone allows editing.
///
/// **Device state, not synced, by decision,** like reading positions: no
/// trigger queues a row and iCloud never hears of it. Read Only is how this
/// device shows a document, not a change to it; `docs/ARCHITECTURE.md` says
/// so under "Sync".
///
/// **Not an edit.** Neither call moves the item's modified date or revision:
/// locking a document does not move it to the top of Recent.
///
/// **Not copied, not backed up, by decision.** Duplicate's copy opens for
/// editing (a copy is usually made to work on, and where a document was left
/// does not go with it either); a backup holds the documents as files, which
/// come back as new documents.
extension LibraryStore {
    /// Whether the item was left read only. False for anything not in the
    /// library, so a document that cannot say opens for editing as before.
    public func isReadOnly(_ itemID: ItemID) throws -> Bool {
        try !db.query("SELECT 1 FROM read_only_items WHERE item_id = ?", [.text(itemID.rawValue)]) { $0.int64(0) }.isEmpty
    }

    /// Remembers that the item is read only, or forgets it. A document or
    /// notebook in the library only: anything else is refused.
    public func setReadOnly(_ readOnly: Bool, for itemID: ItemID) throws {
        try db.transaction {
            guard let item = try item(itemID), !item.isDeleted, item.kind != .file else {
                throw StoreError.itemNotFound
            }
            if readOnly {
                try db.run("""
                    INSERT INTO read_only_items (item_id, modified_at) VALUES (?, ?)
                    ON CONFLICT(item_id) DO UPDATE SET modified_at = excluded.modified_at
                    """, [.text(itemID.rawValue), .date(now())])
            } else {
                try db.run("DELETE FROM read_only_items WHERE item_id = ?", [.text(itemID.rawValue)])
            }
        }
    }
}
