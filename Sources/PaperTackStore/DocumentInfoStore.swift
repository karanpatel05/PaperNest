import Foundation
import PaperTackCore

/// A document's description (`DocumentInfo`), in four nullable columns of
/// its `items` row (schema v26). Part of the item, so it is synced as the
/// item's fields, copied with the item by Duplicate, and gone with it.
extension LibraryStore {
    /// What the person set; empty when nothing is.
    public func documentInfo(of itemID: ItemID) throws -> DocumentInfo {
        guard let info = try db.query("""
            SELECT info_title, info_author, info_subject, info_keywords FROM items WHERE id = ?
            """, [.text(itemID.rawValue)], map: {
            DocumentInfo(title: $0.optionalText(0), author: $0.optionalText(1), subject: $0.optionalText(2),
                         keywords: DocumentInfo.keywords(from: $0.optionalText(3)))
        }).first else { throw StoreError.itemNotFound }
        return info
    }

    /// Keeps `info` as the document's description, trimmed as `DocumentInfo`
    /// trims it, and returns what was kept. Changing it is editing the
    /// document, as renaming it is: its modified date moves. Saving what is
    /// already there changes nothing.
    @discardableResult
    public func setDocumentInfo(_ info: DocumentInfo, of itemID: ItemID) throws -> DocumentInfo {
        let kept = DocumentInfo(title: info.title, author: info.author, subject: info.subject, keywords: info.keywords)
        return try db.transaction {
            guard try documentInfo(of: itemID) != kept else { return kept }
            try db.run("""
                UPDATE items SET info_title = ?, info_author = ?, info_subject = ?, info_keywords = ?, modified_at = ?
                WHERE id = ?
                """, [.optionalText(kept.title), .optionalText(kept.author), .optionalText(kept.subject),
                      .optionalText(kept.keywordLine), .date(now()), .text(itemID.rawValue)])
            return kept
        }
    }
}
