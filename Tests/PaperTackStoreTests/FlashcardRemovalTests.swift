import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Flashcards removed (owner, 2026-12-04: "remove flashcards completely"):
/// schema v32 takes the table, its sync triggers and every sync row of a
/// card, and nothing else; a card's picture is swept like any original
/// nothing names.
@Suite struct FlashcardRemovalTests {
    private func raw(_ dir: borrowing TempDirectory) throws -> SQLiteDatabase {
        try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
    }

    /// A syncing library from v31 with a card and its picture, the card
    /// queued, one confirmed and one held back: v32 leaves the document, its
    /// own sync rows, every other trigger and every index as they were.
    @Test func aLibraryFromV31LosesItsCardsAndNothingElse() async throws {
        let dir = TempDirectory()
        let picture = String(repeating: "c", count: 64)
        let db = try raw(dir)
        for migration in Schema.migrations where migration.version <= 31 { try db.execute(migration.sql) }
        try db.setUserVersion(31)
        try db.execute("""
            UPDATE sync_control SET enabled = 1;
            INSERT INTO items (id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version)
                VALUES ('notebook', 'notebook', 'Biology', NULL, 0, 1, 1, NULL, 1);
            INSERT INTO assets (id, kind, byte_count, original_filename, availability, created_at)
                VALUES ('\(picture)', 'png', 10, NULL, 'local', 1);
            INSERT INTO flashcards (item_id, id, front, back, created_at, modified_at, picture_asset_id, picture_side)
                VALUES ('notebook', 'card-1', 'Q', 'A', 1, 1, '\(picture)', 'front');
            INSERT INTO sync_records (record_type, record_id, system_fields, base_json) VALUES ('flashcard', 'card-0', NULL, '{}');
            INSERT INTO sync_records (record_type, record_id, system_fields, base_json) VALUES ('item', 'notebook', NULL, '{}');
            INSERT INTO sync_deferred (record_type, record_id, record_json, system_fields, reason, received_at)
                VALUES ('flashcard', 'card-2', '{}', NULL, 'parent', 1);
            """)
        let queued = try db.query("SELECT record_type || ' ' || record_id FROM sync_outbox") { $0.text(0) }
        #expect(queued.contains("flashcard card-1") && queued.contains("item notebook"), "\(queued)")
        let triggers = Set(try db.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        let indexes = Set(try db.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
        #expect(triggers.isSuperset(of: LaterTriggers.droppedAfter(31)), "the v31 library has the card triggers to drop")
        db.close()

        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(Schema.latestVersion >= 32)
        #expect(try await store.testAllTriggerNames() == triggers.subtracting(LaterTriggers.droppedAfter(31)))
        #expect(try await store.testAllIndexNames() == indexes)
        let after = try raw(dir)
        #expect(try after.query("SELECT name FROM sqlite_master WHERE name = 'flashcards'") { $0.text(0) }.isEmpty,
                "the table is still there")
        #expect(try after.query("SELECT record_type || ' ' || record_id FROM sync_outbox") { $0.text(0) } == ["item notebook"])
        #expect(try after.query("SELECT record_type || ' ' || record_id FROM sync_records") { $0.text(0) } == ["item notebook"])
        #expect(try after.query("SELECT count(*) FROM sync_deferred") { $0.int(0) }.first == 0)
        #expect(try await store.item(ItemID(rawValue: "notebook"))?.name == "Biology", "the document went too")

        // The picture: nothing names it now, so the sweep takes it.
        #expect(try await store.assetRecord(AssetID(sha256: picture)) != nil)
        _ = try await store.sweepOrphanAssets(gracePeriod: 0)
        #expect(try await store.assetRecord(AssetID(sha256: picture)) == nil, "a card's picture is still kept")
    }

    /// A new library has no flashcards: no table, no triggers.
    @Test func aNewLibraryHasNoFlashcards() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let db = try raw(dir)
        #expect(try db.query("SELECT name FROM sqlite_master WHERE name LIKE '%flashcard%'") { $0.text(0) }.isEmpty)
        #expect(try await store.testAllTriggerNames().isDisjoint(with: LaterTriggers.droppedAfter(31)))
    }
}
