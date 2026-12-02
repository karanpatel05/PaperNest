import Foundation
import PaperTackCore

extension FolderID {
    /// The folder files sent from other apps arrive in. A fixed id rather
    /// than a fresh one, so every device's Inbox is one folder once synced.
    public static let inbox = FolderID(rawValue: "inbox")
}

extension LibraryStore {
    /// The Inbox, ready to receive. Made the first time with `name`, made
    /// unique among the folders at the top; brought back, empty and at the
    /// top, if it was deleted (deleting a folder moves its contents out). A
    /// renamed or moved Inbox stays the Inbox and keeps its name and place.
    public func receivingFolder(named name: String) throws -> Folder {
        let timestamp = now()
        return try db.transaction {
            let id = FolderID.inbox
            let existing = try db.query(
                "SELECT name, parent_id, created_at, modified_at, deleted_at FROM folders WHERE id = ?",
                [.text(id.rawValue)]) { row in
                (name: row.text(0), parent: row.optionalText(1), created: row.date(2), modified: row.date(3),
                 deleted: row.optionalDate(4))
            }.first
            if let existing, existing.deleted == nil {
                return Folder(id: id, name: existing.name, parentID: existing.parent.map(FolderID.init(rawValue:)),
                              createdAt: existing.created, modifiedAt: existing.modified)
            }
            let siblings = try db.query(
                "SELECT name FROM folders WHERE parent_id IS NULL AND deleted_at IS NULL AND id IS NOT ?",
                [.text(id.rawValue)]) { $0.text(0) }
            let unique = NameDeduplicator.uniqueName(name, existing: siblings)
            if let existing {
                try db.run("UPDATE folders SET name = ?, parent_id = NULL, deleted_at = NULL, modified_at = ? WHERE id = ?",
                           [.text(unique), .date(timestamp), .text(id.rawValue)])
                return Folder(id: id, name: unique, createdAt: existing.created, modifiedAt: timestamp)
            }
            try db.run("INSERT INTO folders (id, name, parent_id, created_at, modified_at) VALUES (?, ?, NULL, ?, ?)",
                       [.text(id.rawValue), .text(unique), .date(timestamp), .date(timestamp)])
            return Folder(id: id, name: unique, createdAt: timestamp, modifiedAt: timestamp)
        }
    }
}
