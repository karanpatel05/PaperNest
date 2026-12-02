import Foundation
import PaperTackCore

/// A notebook's or document's flashcards (schema v27): their words, kept in
/// the order they were made, and where each stands in spaced repetition.
///
/// **Studying and editing are not editing a page:** the item's dates do not
/// move. Duplicate copies the cards, each as new. **Synced** (schema v28):
/// each card is a record of its item, its words and its study merged apart
/// (`SyncMerge`; `docs/ARCHITECTURE.md`, "Sync"). A backup carries each deck
/// as a CSV file (`LibraryBackupEntries`).
extension LibraryStore {
    /// The item's cards, oldest first.
    public func flashcards(of itemID: ItemID) throws -> [Flashcard] {
        try db.query("""
            SELECT id, front, back, created_at, modified_at, due_at, interval_days, ease, reviews, lapses, reviewed_at
            FROM flashcards WHERE item_id = ? ORDER BY created_at, id
            """, [.text(itemID.rawValue)]) { s in
            Flashcard(id: Flashcard.ID(rawValue: s.text(0)), itemID: itemID, front: s.text(1), back: s.text(2),
                      createdAt: s.date(3), modifiedAt: s.date(4),
                      schedule: FlashcardSchedule(dueAt: s.isNull(5) ? nil : s.date(5), intervalDays: s.double(6),
                                                  ease: s.double(7), reviews: Int(s.int64(8)), lapses: Int(s.int64(9)),
                                                  lastReviewedAt: s.isNull(10) ? nil : s.date(10)))
        }
    }

    /// A new card for the item, new to study. Its sides are kept as typed,
    /// less white space at either end; both empty is refused.
    public func addFlashcard(front: String, back: String, to itemID: ItemID) throws -> Flashcard {
        let (front, back) = try Self.sides(front, back)
        return try db.transaction {
            guard let item = try item(itemID), !item.isDeleted, item.kind != .file else { throw StoreError.itemNotFound }
            let timestamp = now()
            // Later than every card already there, so the order holds even
            // when the clock does not move between two cards.
            let last = try db.query("SELECT max(created_at) FROM flashcards WHERE item_id = ?", [.text(itemID.rawValue)]) {
                $0.isNull(0) ? nil : $0.date(0)
            }.first ?? nil
            let created = last.map { max(timestamp, $0.addingTimeInterval(0.001)) } ?? timestamp
            let card = Flashcard(itemID: itemID, front: front, back: back, createdAt: created, modifiedAt: created)
            try db.run("""
                INSERT INTO flashcards (item_id, id, front, back, created_at, modified_at) VALUES (?, ?, ?, ?, ?, ?)
                """, [.text(itemID.rawValue), .text(card.id.rawValue), .text(front), .text(back),
                      .date(card.createdAt), .date(card.modifiedAt)])
            return card
        }
    }

    /// New words for a card; where it stands in study is kept.
    @discardableResult
    public func updateFlashcard(_ id: Flashcard.ID, of itemID: ItemID, front: String, back: String) throws -> Flashcard {
        let (front, back) = try Self.sides(front, back)
        return try db.transaction {
            let timestamp = now()
            let changed = try db.run("""
                UPDATE flashcards SET front = ?, back = ?, modified_at = ? WHERE item_id = ? AND id = ?
                """, [.text(front), .text(back), .date(timestamp), .text(itemID.rawValue), .text(id.rawValue)])
            guard changed > 0, let card = try flashcards(of: itemID).first(where: { $0.id == id }) else {
                throw StoreError.itemNotFound
            }
            return card
        }
    }

    /// Records an answer: where the card stands after `grade`, answered now.
    @discardableResult
    public func reviewFlashcard(_ id: Flashcard.ID, of itemID: ItemID, grade: FlashcardGrade) throws -> Flashcard {
        try db.transaction {
            guard var card = try flashcards(of: itemID).first(where: { $0.id == id }) else { throw StoreError.itemNotFound }
            card.schedule = FlashcardScheduler.next(after: card.schedule, grade: grade, at: now())
            let s = card.schedule
            try db.run("""
                UPDATE flashcards SET due_at = ?, interval_days = ?, ease = ?, reviews = ?, lapses = ?, reviewed_at = ?
                WHERE item_id = ? AND id = ?
                """, [s.dueAt.map(SQLValue.date) ?? .null, .double(s.intervalDays), .double(s.ease),
                      .int(Int64(s.reviews)), .int(Int64(s.lapses)), s.lastReviewedAt.map(SQLValue.date) ?? .null,
                      .text(itemID.rawValue), .text(id.rawValue)])
            return card
        }
    }

    public func deleteFlashcard(_ id: Flashcard.ID, of itemID: ItemID) throws {
        try db.transaction {
            let removed = try db.run("DELETE FROM flashcards WHERE item_id = ? AND id = ?",
                                     [.text(itemID.rawValue), .text(id.rawValue)])
            guard removed > 0 else { throw StoreError.itemNotFound }
        }
    }

    /// Copies `source`'s cards to `copy`, each with an id of its own and new
    /// to study. Inside the caller's transaction (Duplicate's).
    func copyFlashcards(from source: ItemID, to copy: ItemID) throws {
        let timestamp = now()
        for (index, card) in try flashcards(of: source).enumerated() {
            let created = timestamp.addingTimeInterval(Double(index) * 0.001)
            try db.run("""
                INSERT INTO flashcards (item_id, id, front, back, created_at, modified_at) VALUES (?, ?, ?, ?, ?, ?)
                """, [.text(copy.rawValue), .text(Flashcard.ID.make().rawValue), .text(card.front), .text(card.back),
                      .date(created), .date(created)])
        }
    }

    private static func sides(_ front: String, _ back: String) throws -> (String, String) {
        let front = front.trimmingCharacters(in: .whitespacesAndNewlines)
        let back = back.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !front.isEmpty || !back.isEmpty else { throw StoreError.invalidOrder }
        return (front, back)
    }
}
