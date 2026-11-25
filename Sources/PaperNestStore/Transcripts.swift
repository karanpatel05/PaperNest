import Foundation
import PaperNestCore

/// What was said in an audio or video file item (schema v22): recognised on
/// the device, then corrected by hand.
///
/// **Not synced, by decision,** like bookmarks: no trigger queues a row and
/// iCloud never hears of it (`docs/ARCHITECTURE.md`, "Sync").
///
/// **Transcribing is not editing the file.** None of these calls moves the
/// item's modified date or revision.
extension LibraryStore {
    /// The item's transcript, or nil. One that cannot be read is nil too.
    public func transcript(of itemID: ItemID) throws -> Transcript? {
        try db.query("SELECT locale, lines_json, edited, created_at, modified_at FROM transcripts WHERE item_id = ?",
                     [.text(itemID.rawValue)]) { row -> Transcript? in
            guard let lines = try? decoder.decode([TranscriptLine].self, from: Data(row.text(1).utf8)) else { return nil }
            return Transcript(locale: row.text(0), lines: lines, edited: row.bool(2),
                              createdAt: row.date(3), modifiedAt: row.date(4))
        }.first ?? nil
    }

    /// Keeps `transcript` as the item's, in place of any it had. A file item
    /// in the library only: a document, a deleted item or one that is not
    /// there is refused.
    public func saveTranscript(_ transcript: Transcript, for itemID: ItemID) throws {
        let json = String(decoding: try Self.linesEncoder.encode(transcript.lines), as: UTF8.self)
        try db.transaction {
            guard let item = try item(itemID), !item.isDeleted, item.kind == .file else {
                throw StoreError.itemNotFound
            }
            try db.run("""
                INSERT INTO transcripts (item_id, locale, lines_json, edited, created_at, modified_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(item_id) DO UPDATE SET locale = excluded.locale, lines_json = excluded.lines_json,
                    edited = excluded.edited, created_at = excluded.created_at, modified_at = excluded.modified_at
                """, [.text(itemID.rawValue), .text(transcript.locale), .text(json), .bool(transcript.edited),
                      .date(transcript.createdAt), .date(transcript.modifiedAt)])
        }
    }

    /// Changes one line's words, as the person corrected them, and returns
    /// the transcript as it now is. The words are tidied (spaces at the ends);
    /// a line left empty is kept, empty, at its time.
    @discardableResult
    public func setTranscriptLine(_ index: Int, to text: String, of itemID: ItemID) throws -> Transcript {
        try db.transaction {
            guard var transcript = try transcript(of: itemID), transcript.lines.indices.contains(index) else {
                throw StoreError.itemNotFound
            }
            transcript.lines[index].text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            transcript.edited = true
            transcript.modifiedAt = now()
            let json = String(decoding: try Self.linesEncoder.encode(transcript.lines), as: UTF8.self)
            try db.run("UPDATE transcripts SET lines_json = ?, edited = 1, modified_at = ? WHERE item_id = ?",
                       [.text(json), .date(transcript.modifiedAt), .text(itemID.rawValue)])
            return transcript
        }
    }

    /// Lines as JSON, keys sorted so the same lines are the same text.
    private static var linesEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// Removes the item's transcript; nothing happens if it had none.
    public func deleteTranscript(of itemID: ItemID) throws {
        try db.run("DELETE FROM transcripts WHERE item_id = ?", [.text(itemID.rawValue)])
    }
}
