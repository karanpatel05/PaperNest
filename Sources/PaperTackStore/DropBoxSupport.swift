import CryptoKit
import Foundation
import PaperTackCore

/// What PaperTack's folder in the Files app needs from the library: whether
/// a file's exact bytes are already held by an item someone can open (so the
/// file may go), and a folder inside another found or made by name.
extension LibraryStore {
    /// Whether an item that is not in Recently Deleted holds these bytes as
    /// one of its pages or as its file. Undo history, Recently Deleted and
    /// assets set aside do not count: they are all thrown away in time.
    public func isAssetHeldByLiveItem(_ id: AssetID) throws -> Bool {
        let rows = try db.query("""
            SELECT 1 WHERE EXISTS (SELECT 1 FROM pages p JOIN items i ON i.id = p.item_id
                                   WHERE p.asset_id = ? AND i.deleted_at IS NULL)
                        OR EXISTS (SELECT 1 FROM file_items f JOIN items i ON i.id = f.item_id
                                   WHERE f.asset_id = ? AND i.deleted_at IS NULL)
            """, [.text(id.sha256), .text(id.sha256)]) { $0.int(0) }
        return !rows.isEmpty
    }

    /// The folder named `name` directly inside `parent`, made if there is
    /// none. One in Recently Deleted is not brought back: a new one is made.
    public func childFolder(named name: String, in parent: FolderID) throws -> Folder {
        let found = try db.query("""
            SELECT id, created_at, modified_at FROM folders
            WHERE parent_id = ? AND name = ? AND deleted_at IS NULL
            ORDER BY created_at LIMIT 1
            """, [.text(parent.rawValue), .text(name)]) { row in
            Folder(id: FolderID(rawValue: row.text(0)), name: name, parentID: parent,
                   createdAt: row.date(1), modifiedAt: row.date(2))
        }.first
        if let found { return found }
        return try createFolder(named: name, parentID: parent)
    }
}

extension AssetFileStore {
    /// The id these bytes would be stored under: the SHA-256 of the file,
    /// read a buffer at a time so a large file is never held in memory.
    public static func assetID(ofContentsOf url: URL) throws -> AssetID {
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        var digest = SHA256()
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            digest.update(data: chunk)
        }
        return AssetID(sha256: digest.finalize().map { String(format: "%02x", $0) }.joined())
    }
}
