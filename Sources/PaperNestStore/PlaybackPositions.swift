import Foundation
import PaperNestCore

/// Where an audio or video file item was left (schema v21), so it opens there
/// again.
///
/// **Not synced, by decision,** like bookmarks: no trigger queues a row and
/// iCloud never hears of it. Where a file was left on one device is that
/// device's; `docs/ARCHITECTURE.md` says so under "Sync".
///
/// **Listening is not editing.** Neither call moves the item's modified date
/// or revision: playing a recording does not move it to the top of Recent.
/// Which positions are worth keeping (not the first or last seconds, not a
/// short clip) is the player's decision; this only keeps what it is given.
extension LibraryStore {
    /// Where the item was left, in seconds from its start, or nil.
    public func playbackPosition(of itemID: ItemID) throws -> Double? {
        try db.query("SELECT seconds FROM playback_positions WHERE item_id = ?",
                     [.text(itemID.rawValue)]) { $0.double(0) }.first
    }

    /// Remembers where the item was left. Nil, or a time that is not a time
    /// (negative, not finite), forgets it. A file item that is in the library
    /// only: a document, a deleted item or one that is not there is refused.
    public func setPlaybackPosition(_ seconds: Double?, of itemID: ItemID) throws {
        try db.transaction {
            guard let item = try item(itemID), !item.isDeleted, item.kind == .file else {
                throw StoreError.itemNotFound
            }
            guard let seconds, seconds.isFinite, seconds >= 0 else {
                try db.run("DELETE FROM playback_positions WHERE item_id = ?", [.text(itemID.rawValue)])
                return
            }
            try db.run("""
                INSERT INTO playback_positions (item_id, seconds, modified_at) VALUES (?, ?, ?)
                ON CONFLICT(item_id) DO UPDATE SET seconds = excluded.seconds, modified_at = excluded.modified_at
                """, [.text(itemID.rawValue), .double(seconds), .date(now())])
        }
    }
}
