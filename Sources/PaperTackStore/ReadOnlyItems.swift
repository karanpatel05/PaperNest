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
/// **It locks the document from outside its editor too** (owner, 2026-12-03:
/// "Yes, lock everything except reading"): `rename` and making, editing or
/// deleting its flashcards are refused with `StoreError.readOnly`, wherever
/// they are asked from (the library, Home, the Flashcards place). Studying a
/// card is allowed. Organising is not changing it: Favorite, a colour label,
/// moving it to a folder or to Recently Deleted stay allowed (the PM's call).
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

    /// Refuses a change to an item left read only. Called inside the
    /// caller's transaction, so the check and the change are one.
    func refuseIfReadOnly(_ itemID: ItemID) throws {
        if try isReadOnly(itemID) { throw StoreError.readOnly }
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
