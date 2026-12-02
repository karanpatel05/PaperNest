import Foundation
import PaperTackCore

/// What was said in an audio or video file item (schema v22): recognised on
/// the device, then corrected by hand.
///
/// **Not synced, by decision,** like bookmarks: no trigger queues a row and
/// iCloud never hears of it (`docs/ARCHITECTURE.md`, "Sync").
///
/// **Transcribing is not editing the file.** None of these calls moves the
/// item's modified date or revision.
///
/// **Findable.** A transcript's words are one `search_index` row, field
/// `transcript`, with no page (as a title has), rewritten in the same
/// transaction as every save, correction and delete.
extension LibraryStore {
    /// The `search_index` field a transcript's words are under.
    static let transcriptField = "transcript"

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
            try reindexTranscript(of: itemID, transcript)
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
            try reindexTranscript(of: itemID, transcript)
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
        try db.transaction {
            try db.run("DELETE FROM transcripts WHERE item_id = ?", [.text(itemID.rawValue)])
            try reindexTranscript(of: itemID, nil)
        }
    }

    /// The item's transcript words as the index holds them: its lines, one
    /// to a line of text, or nothing.
    private func reindexTranscript(of itemID: ItemID, _ transcript: Transcript?) throws {
        try db.run("DELETE FROM search_index WHERE item_id = ? AND field = ?",
                   [.text(itemID.rawValue), .text(Self.transcriptField)])
        let words = transcript?.lines.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") ?? ""
        guard !words.isEmpty else { return }
        try db.run("INSERT INTO search_index (item_id, page_id, field, content) VALUES (?, NULL, ?, ?)",
                   [.text(itemID.rawValue), .text(Self.transcriptField), .text(words)])
    }

    /// Where in the recording a spoken hit was said: the start of the first
    /// line holding the snippet's first matched words, letter case and
    /// accents aside; the first line if none does.
    func spokenTime(of itemID: ItemID, matching snippet: SearchSnippet) throws -> Double? {
        guard let lines = try transcript(of: itemID)?.lines, !lines.isEmpty else { return nil }
        let fold = { (text: String) in text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        guard let matched = snippet.runs.first(where: \.isMatch).map({ fold($0.text) }), !matched.isEmpty else {
            return lines[0].start
        }
        return (lines.first { fold($0.text).contains(matched) } ?? lines[0]).start
    }
}
