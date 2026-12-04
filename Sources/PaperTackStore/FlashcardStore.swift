import Foundation
import PaperTackCore

/// What becomes of a card's picture when it is saved.
public enum FlashcardPictureEdit: Sendable, Equatable {
    /// As it is; a new card has none.
    case unchanged
    /// No picture.
    case removed
    /// A new picture, already written durably, shown on `side`.
    case staged(AssetFileStore.StagedAsset, FlashcardPicture.Side)
    /// The card's picture, moved to `side`.
    case side(FlashcardPicture.Side)

    /// The new picture and its side, for `.staged`.
    var staged: (asset: AssetFileStore.StagedAsset, side: FlashcardPicture.Side)? {
        guard case .staged(let asset, let side) = self else { return nil }
        return (asset, side)
    }
}

/// A notebook's or document's flashcards (schema v27): their words, kept in
/// the order they were made, and where each stands in spaced repetition.
///
/// **Studying and editing are not editing a page:** the item's dates do not
/// move. Duplicate copies the cards, each as new. **Synced** (schema v28):
/// each card is a record of its item, its words and its study merged apart
/// (`SyncMerge`; `docs/ARCHITECTURE.md`, "Sync"). A backup carries each deck
/// as a CSV file (`LibraryBackupEntries`).
///
/// **A picture** (schema v30): at most one, on the front or the back, an
/// image original named by the card's row and kept from the sweep while a
/// card names it (`assetsKeptAside`). It is part of the card's words: a new
/// picture or side moves `modifiedAt`, and syncs and merges with them. A
/// card with a picture may have no words at all.
extension LibraryStore {
    /// The item's cards, oldest first.
    public func flashcards(of itemID: ItemID) throws -> [Flashcard] {
        try db.query("""
            SELECT \(Self.cardColumns) FROM flashcards WHERE item_id = ? ORDER BY created_at, id
            """, [.text(itemID.rawValue)], map: Self.card)
    }

    /// Every card in the library, each deck's oldest first: the cards of
    /// notebooks and documents not in Recently Deleted. For studying them
    /// all at once (the library's Flashcards).
    public func allFlashcards() throws -> [Flashcard] {
        try db.query("""
            SELECT f.item_id, f.id, f.front, f.back, f.created_at, f.modified_at, f.due_at, f.interval_days, f.ease,
                   f.reviews, f.lapses, f.reviewed_at, f.picture_asset_id, f.picture_side
            FROM flashcards f JOIN items i ON i.id = f.item_id
            WHERE i.deleted_at IS NULL
            ORDER BY f.item_id, f.created_at, f.id
            """, map: Self.card)
    }

    /// The notebooks and documents that have cards, by name, as the
    /// library's Flashcards lists them; none in Recently Deleted.
    public func flashcardDecks() throws -> [(id: ItemID, name: String)] {
        try db.query("""
            SELECT i.id, i.name FROM items i
            WHERE i.deleted_at IS NULL AND EXISTS (SELECT 1 FROM flashcards f WHERE f.item_id = i.id)
            ORDER BY i.name COLLATE NOCASE, i.id
            """) { (ItemID(rawValue: $0.text(0)), $0.text(1)) }
    }

    /// In the order `card(_:)` reads them; `allFlashcards` names the same
    /// columns of its join.
    private static let cardColumns = """
        item_id, id, front, back, created_at, modified_at, due_at, interval_days, ease, reviews, lapses, reviewed_at,
        picture_asset_id, picture_side
        """

    private static func card(_ s: Statement) -> Flashcard {
        Flashcard(id: Flashcard.ID(rawValue: s.text(1)), itemID: ItemID(rawValue: s.text(0)), front: s.text(2), back: s.text(3),
                  createdAt: s.date(4), modifiedAt: s.date(5),
                  schedule: FlashcardSchedule(dueAt: s.isNull(6) ? nil : s.date(6), intervalDays: s.double(7),
                                              ease: s.double(8), reviews: Int(s.int64(9)), lapses: Int(s.int64(10)),
                                              lastReviewedAt: s.isNull(11) ? nil : s.date(11)),
                  picture: picture(s.optionalText(12), s.optionalText(13)))
    }

    /// A new card for the item, new to study. Its sides are kept as typed,
    /// less white space at either end; both empty is refused unless it has a
    /// picture (`.staged`; any other edit means none).
    public func addFlashcard(front: String, back: String, picture: FlashcardPictureEdit = .unchanged,
                             to itemID: ItemID) throws -> Flashcard {
        let staged = picture.staged
        if let staged { try Self.checkPicture(staged.asset) }
        let (front, back) = try Self.sides(front, back, hasPicture: staged != nil)
        return try db.transaction {
            guard let item = try item(itemID), !item.isDeleted, item.kind != .file else { throw StoreError.itemNotFound }
            try refuseIfReadOnly(itemID)
            let timestamp = now()
            // Later than every card already there, so the order holds even
            // when the clock does not move between two cards.
            let last = try db.query("SELECT max(created_at) FROM flashcards WHERE item_id = ?", [.text(itemID.rawValue)]) {
                $0.isNull(0) ? nil : $0.date(0)
            }.first ?? nil
            let created = last.map { max(timestamp, $0.addingTimeInterval(0.001)) } ?? timestamp
            var card = Flashcard(itemID: itemID, front: front, back: back, createdAt: created, modifiedAt: created)
            if let staged {
                try insertAssetRows([staged.asset], at: timestamp)
                card.picture = FlashcardPicture(assetID: staged.asset.id, side: staged.side)
            }
            try db.run("""
                INSERT INTO flashcards (item_id, id, front, back, created_at, modified_at, picture_asset_id, picture_side)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, [.text(itemID.rawValue), .text(card.id.rawValue), .text(front), .text(back),
                      .date(card.createdAt), .date(card.modifiedAt)] + Self.pictureValues(card.picture))
            return card
        }
    }

    /// New words, and perhaps a new picture or side, for a card; where it
    /// stands in study is kept.
    @discardableResult
    public func updateFlashcard(_ id: Flashcard.ID, of itemID: ItemID, front: String, back: String,
                                picture: FlashcardPictureEdit = .unchanged) throws -> Flashcard {
        if let staged = picture.staged { try Self.checkPicture(staged.asset) }
        return try db.transaction {
            guard let card = try flashcards(of: itemID).first(where: { $0.id == id }) else { throw StoreError.itemNotFound }
            try refuseIfReadOnly(itemID)
            let timestamp = now()
            let kept: FlashcardPicture? = switch picture {
            case .unchanged: card.picture
            case .removed: nil
            case .staged(let asset, let side): FlashcardPicture(assetID: asset.id, side: side)
            case .side(let side): card.picture.map { FlashcardPicture(assetID: $0.assetID, side: side) }
            }
            let (front, back) = try Self.sides(front, back, hasPicture: kept != nil)
            if let staged = picture.staged { try insertAssetRows([staged.asset], at: timestamp) }
            try db.run("""
                UPDATE flashcards SET front = ?, back = ?, modified_at = ?, picture_asset_id = ?, picture_side = ?
                WHERE item_id = ? AND id = ?
                """, [.text(front), .text(back), .date(timestamp)] + Self.pictureValues(kept)
                    + [.text(itemID.rawValue), .text(id.rawValue)])
            guard let saved = try flashcards(of: itemID).first(where: { $0.id == id }) else { throw StoreError.itemNotFound }
            return saved
        }
    }

    /// Records an answer: where the card stands after `grade`, answered now.
    /// Allowed while the document is read only: studying a card is not
    /// changing it (making, editing and deleting are refused then).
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

    /// Deletes a card. Its picture goes at the next sweep if nothing else
    /// uses it.
    public func deleteFlashcard(_ id: Flashcard.ID, of itemID: ItemID) throws {
        try db.transaction {
            try refuseIfReadOnly(itemID)
            let removed = try db.run("DELETE FROM flashcards WHERE item_id = ? AND id = ?",
                                     [.text(itemID.rawValue), .text(id.rawValue)])
            guard removed > 0 else { throw StoreError.itemNotFound }
        }
    }

    /// Where a card's picture is on this device. The file is there only when
    /// `flashcardPictureIsOnlyInICloud` is false: opening the document
    /// downloads it with the rest (`syncAssetIDs(of:)`).
    public func flashcardPictureURL(_ picture: FlashcardPicture) throws -> URL {
        try originalURL(for: picture.assetID)
    }

    /// Whether the picture was put on the card on another device and has not
    /// downloaded here yet.
    public func flashcardPictureIsOnlyInICloud(_ picture: FlashcardPicture) throws -> Bool {
        try assetRecord(picture.assetID)?.availability == .remoteOnly
    }

    /// Copies `source`'s cards to `copy`, each with an id of its own and new
    /// to study; a picture is the same original, shared. Inside the caller's
    /// transaction (Duplicate's).
    func copyFlashcards(from source: ItemID, to copy: ItemID) throws {
        let timestamp = now()
        for (index, card) in try flashcards(of: source).enumerated() {
            let created = timestamp.addingTimeInterval(Double(index) * 0.001)
            try db.run("""
                INSERT INTO flashcards (item_id, id, front, back, created_at, modified_at, picture_asset_id, picture_side)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, [.text(copy.rawValue), .text(Flashcard.ID.make().rawValue), .text(card.front), .text(card.back),
                      .date(created), .date(created)] + Self.pictureValues(card.picture))
        }
    }

    /// Every original a card's picture uses: none may go at the sweep.
    func assetsKeptByFlashcards() throws -> Set<AssetID> {
        Set(try db.query("SELECT picture_asset_id FROM flashcards WHERE picture_asset_id IS NOT NULL") {
            AssetID(sha256: $0.text(0))
        })
    }

    func isAssetKeptByFlashcard(_ asset: AssetID) throws -> Bool {
        try !db.query("SELECT 1 FROM flashcards WHERE picture_asset_id = ? LIMIT 1", [.text(asset.sha256)]) {
            $0.int(0)
        }.isEmpty
    }

    /// A picture as two columns: nothing, or one the store can read back.
    /// A side it does not know (a newer app's) reads as the front.
    static func picture(_ asset: String?, _ side: String?) -> FlashcardPicture? {
        guard let asset, !asset.isEmpty else { return nil }
        return FlashcardPicture(assetID: AssetID(sha256: asset), side: side.flatMap(FlashcardPicture.Side.init) ?? .front)
    }

    private static func pictureValues(_ picture: FlashcardPicture?) -> [SQLValue] {
        [.optionalText(picture?.assetID.sha256), .optionalText(picture?.side.rawValue)]
    }

    private static func checkPicture(_ asset: AssetFileStore.StagedAsset) throws {
        guard asset.kind.isDrawableImage else { throw StoreError.invalidPlacement }
    }

    private static func sides(_ front: String, _ back: String, hasPicture: Bool) throws -> (String, String) {
        let front = front.trimmingCharacters(in: .whitespacesAndNewlines)
        let back = back.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !front.isEmpty || !back.isEmpty || hasPicture else { throw StoreError.invalidOrder }
        return (front, back)
    }
}
