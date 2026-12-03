import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Flashcards in the library (schema v27): kept in the order made, words and
/// study kept apart, gone with their item, copied new by Duplicate, queued
/// for iCloud (v28), and libraries from v26 and v27 opening as they should.
/// A picture on a card (v30): kept on its side, moved, removed, kept from
/// the sweep while a card names it, shared by a duplicate, and a v29 library
/// opening with nothing else changed.
@Suite struct FlashcardStoreTests {
    private func notebook(_ store: LibraryStore, name: String = "Biology") async throws -> PaperTackCore.LibraryItem {
        try await store.createItem(kind: .notebook, name: name,
                                   pages: [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))],
                                   assets: [])
    }

    @Test func cardsAreKeptInTheOrderMadeAndStayAfterReopening() async throws {
        let dir = TempDirectory()
        let item: PaperTackCore.LibraryItem
        do {
            let store = try LibraryStore(directory: dir.url)
            item = try await notebook(store)
            #expect(try await store.flashcards(of: item.id).isEmpty)
            _ = try await store.addFlashcard(front: "  Mitochondria  ", back: "The cell's power plant\n", to: item.id)
            _ = try await store.addFlashcard(front: "Ribosome", back: "Makes proteins", to: item.id)
            _ = try await store.addFlashcard(front: "", back: "Only an answer", to: item.id)
        }
        let store = try LibraryStore(directory: dir.url)
        let cards = try await store.flashcards(of: item.id)
        #expect(cards.map(\.front) == ["Mitochondria", "Ribosome", ""])
        #expect(cards.first?.back == "The cell's power plant", "trimmed at either end")
        #expect(cards.allSatisfy { $0.schedule == .new })
    }

    @Test func aCardWithNothingOnEitherSideOrForAFileIsRefused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        await #expect(throws: StoreError.invalidOrder) { _ = try await store.addFlashcard(front: " ", back: "\n", to: item.id) }
        await #expect(throws: StoreError.itemNotFound) {
            _ = try await store.addFlashcard(front: "Q", back: "A", to: ItemID(rawValue: "nope"))
        }
    }

    /// Words and study are kept apart: an edit keeps where the card stands,
    /// an answer keeps its words. Neither moves the notebook's dates.
    @Test func editingKeepsItsStudyAndStudyingKeepsItsWords() async throws {
        let dir = TempDirectory()
        let clock = TestClock()
        let store = try LibraryStore(directory: dir.url, now: { clock.now })
        let item = try await notebook(store)
        let card = try await store.addFlashcard(front: "Osmosis", back: "Water through a membrane", to: item.id)
        clock.advance(days: 1)
        let studied = try await store.reviewFlashcard(card.id, of: item.id, grade: .good)
        #expect(studied.schedule.intervalDays == 2 && studied.schedule.reviews == 1)
        #expect(studied.schedule.lastReviewedAt == clock.now && studied.modifiedAt == card.modifiedAt)
        clock.advance(days: 1)
        let edited = try await store.updateFlashcard(card.id, of: item.id, front: "Osmosis?", back: "Water moving through a membrane")
        #expect(edited.schedule == studied.schedule, "where it stands is kept")
        #expect(edited.front == "Osmosis?" && edited.modifiedAt == clock.now)
        let after = try #require(try await store.item(item.id))
        #expect(after.modifiedAt == item.modifiedAt, "studying and editing cards is not editing the notebook")
        try await store.deleteFlashcard(card.id, of: item.id)
        #expect(try await store.flashcards(of: item.id).isEmpty)
        await #expect(throws: StoreError.itemNotFound) { try await store.deleteFlashcard(card.id, of: item.id) }
    }

    @Test func cardsGoWithTheirNotebook() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        _ = try await store.addFlashcard(front: "Q", back: "A", to: item.id)
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.flashcards(of: item.id).count == 1, "binned, not gone")
        try await store.deletePermanently([item.id])
        #expect(try await store.flashcards(of: item.id).isEmpty)
    }

    /// Duplicate copies the cards, each with an id of its own and new to study.
    @Test func aDuplicateHasTheCardsNewToStudy() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let first = try await store.addFlashcard(front: "Q1", back: "A1", to: item.id)
        _ = try await store.addFlashcard(front: "Q2", back: "A2", to: item.id)
        try await store.reviewFlashcard(first.id, of: item.id, grade: .easy)
        let copy = try #require(try await store.duplicateItems([item.id]).first)
        let copied = try await store.flashcards(of: copy.id)
        #expect(copied.map(\.front) == ["Q1", "Q2"])
        #expect(copied.allSatisfy { $0.schedule.isNew })
        let originals = Set(try await store.flashcards(of: item.id).map(\.id))
        #expect(Set(copied.map(\.id)).isDisjoint(with: originals))
    }

    /// Synced since v28: making, studying and editing a card queue it once;
    /// deleting one never sent only takes it off the queue.
    @Test func cardsAreQueuedForICloud() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let item = try await notebook(store)
        let queued = try await store.testQueuedForSync()
        let card = try await store.addFlashcard(front: "Q", back: "A", to: item.id)
        try await store.reviewFlashcard(card.id, of: item.id, grade: .good)
        try await store.updateFlashcard(card.id, of: item.id, front: "Q?", back: "A")
        let added = try await store.testQueuedForSync().filter { !queued.contains($0) }
        #expect(added.count == 1 && added.first?.hasPrefix("flashcard \(card.id.rawValue) save ") == true, "\(added)")
        try await store.deleteFlashcard(card.id, of: item.id)
        #expect(try await store.testQueuedForSync() == queued)
    }

    /// A library as v27 left it, from the migrations up to v27: a notebook
    /// and a card, none queued. `syncOn` says whether it was syncing.
    private func libraryFromV27(at url: URL, syncOn: Bool) throws -> String {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let raw = try SQLiteDatabase(path: url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 27 { try raw.execute(migration.sql) }
        try raw.setUserVersion(27)
        try raw.execute("""
            UPDATE sync_control SET enabled = \(syncOn ? 1 : 0);
            INSERT INTO items (id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version)
                VALUES ('notebook', 'notebook', 'Biology', NULL, 0, 1, 1, NULL, 1);
            INSERT INTO flashcards (item_id, id, front, back, created_at, modified_at) VALUES ('notebook', 'card-1', 'Q', 'A', 1, 1);
            """)
        #expect(try raw.query("SELECT count(*) FROM sync_outbox WHERE record_type = 'flashcard'") { $0.int(0) } == [0])
        raw.close()
        return "card-1"
    }

    /// Already syncing when v28 arrives: no trigger saw its cards and the full
    /// reconcile only runs when sync is turned on, so v28 queues them.
    @Test func cardsKeptUnderV27AreQueuedWhenSyncWasOn() async throws {
        let dir = TempDirectory()
        let card = try libraryFromV27(at: dir.url, syncOn: true)
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        let queued = try await store.testQueuedForSync().filter { $0.hasPrefix("flashcard ") }
        #expect(queued.count == 1 && queued.first?.hasPrefix("flashcard \(card) save ") == true, "\(queued)")
    }

    /// Not syncing: v28 queues nothing, and turning sync on queues them.
    @Test func cardsKeptUnderV27WaitForSyncToBeTurnedOn() async throws {
        let dir = TempDirectory()
        let card = try libraryFromV27(at: dir.url, syncOn: false)
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.testQueuedForSync().isEmpty)
        try await store.syncSetEnabled(true)
        #expect(try await store.testQueuedForSync().contains { $0.hasPrefix("flashcard \(card) save ") })
    }

    /// A library from v26 opens at v27 with the table, and nothing else
    /// changed: the same triggers and indexes.
    @Test func aLibraryFromV26OpensWithItsTriggersAndIndexesAsTheyWere() async throws {
        let dir = TempDirectory()
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 26 { try raw.execute(migration.sql) }
        try raw.setUserVersion(26)
        let triggers = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        let indexes = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
        raw.close()
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(try await store.testAllTriggerNames().subtracting(LaterTriggers.after(26)) == triggers)
        #expect(try await store.testAllIndexNames() == indexes)
        let item = try await notebook(store)
        _ = try await store.addFlashcard(front: "Q", back: "A", to: item.id)
        #expect(try await store.flashcards(of: item.id).count == 1)
    }

    // MARK: - A picture on a card (schema v30)

    /// A picture written durably, as the editor gets it from the lasso.
    private func stagedPicture(_ store: LibraryStore, _ tag: String = "lasso") throws -> AssetFileStore.StagedAsset {
        try store.assets.store(Data("PNG-synthetic-\(tag)".utf8), kind: .png, originalFilename: nil)
    }

    /// Kept on the side it was put, with no words needed; moved, kept as it
    /// is, and removed; a card with no words left cannot lose its picture.
    @Test func aCardKeepsAPictureOnTheSideItWasPut() async throws {
        let dir = TempDirectory()
        let clock = TestClock()
        let item: PaperTackCore.LibraryItem
        let staged: AssetFileStore.StagedAsset
        let card: Flashcard
        do {
            let store = try LibraryStore(directory: dir.url, now: { clock.now })
            item = try await notebook(store)
            staged = try stagedPicture(store)
            card = try await store.addFlashcard(front: " ", back: "", picture: .staged(staged, .front), to: item.id)
            #expect(card.picture == FlashcardPicture(assetID: staged.id, side: .front))
        }
        let store = try LibraryStore(directory: dir.url, now: { clock.now })
        let kept = try #require(try await store.flashcards(of: item.id).first)
        #expect(kept.picture == FlashcardPicture(assetID: staged.id, side: .front) && kept.front.isEmpty, "after reopening")
        let url = try await store.flashcardPictureURL(try #require(kept.picture))
        #expect(try Data(contentsOf: url) == Data("PNG-synthetic-lasso".utf8))
        #expect(try await !store.flashcardPictureIsOnlyInICloud(try #require(kept.picture)))

        clock.advance(days: 1)
        let moved = try await store.updateFlashcard(card.id, of: item.id, front: "Label the heart", back: "",
                                                    picture: .side(.back))
        #expect(moved.picture?.side == .back && moved.picture?.assetID == staged.id)
        #expect(moved.modifiedAt == clock.now, "a picture moved is an edit of the card's words")
        let unchanged = try await store.updateFlashcard(card.id, of: item.id, front: "Label the heart", back: "Atria")
        #expect(unchanged.picture == moved.picture, "an edit of the words keeps the picture")
        let removed = try await store.updateFlashcard(card.id, of: item.id, front: "Label the heart", back: "Atria",
                                                      picture: .removed)
        #expect(removed.picture == nil)
        let bare = try await store.addFlashcard(front: "", back: "", picture: .staged(try stagedPicture(store, "2"), .back),
                                                to: item.id)
        await #expect(throws: StoreError.invalidOrder) {
            _ = try await store.updateFlashcard(bare.id, of: item.id, front: "", back: "", picture: .removed)
        }
        let document = try store.assets.store(Data("%PDF".utf8), kind: .pdf, originalFilename: nil)
        await #expect(throws: StoreError.invalidPlacement) {
            _ = try await store.addFlashcard(front: "Q", back: "", picture: .staged(document, .front), to: item.id)
        }
    }

    /// The sweep leaves a card's picture while the card names it; a picture
    /// replaced, or its card deleted, goes at the next sweep.
    @Test func aCardsPictureIsKeptFromTheSweepUntilTheCardGoes() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let first = try stagedPicture(store, "first")
        let card = try await store.addFlashcard(front: "Q", back: "A", picture: .staged(first, .front), to: item.id)
        _ = try await store.sweepOrphanAssets(gracePeriod: 0)
        #expect(try await store.assetRecord(first.id) != nil, "kept while the card names it")
        #expect(FileManager.default.fileExists(atPath: store.assets.url(for: first.id, kind: .png).path))

        let second = try stagedPicture(store, "second")
        try await store.updateFlashcard(card.id, of: item.id, front: "Q", back: "A", picture: .staged(second, .back))
        _ = try await store.sweepOrphanAssets(gracePeriod: 0)
        #expect(try await store.assetRecord(first.id) == nil, "the picture replaced goes")
        #expect(try await store.assetRecord(second.id) != nil)

        try await store.deleteFlashcard(card.id, of: item.id)
        _ = try await store.sweepOrphanAssets(gracePeriod: 0)
        #expect(try await store.assetRecord(second.id) == nil, "its card deleted, it goes")
        #expect(!FileManager.default.fileExists(atPath: store.assets.url(for: second.id, kind: .png).path))
    }

    /// Duplicate's cards share the original's picture; the first notebook
    /// deleted for good, the copy's picture stays.
    @Test func aDuplicateSharesTheCardsPicture() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let staged = try stagedPicture(store)
        _ = try await store.addFlashcard(front: "Q", back: "", picture: .staged(staged, .back), to: item.id)
        let copy = try #require(try await store.duplicateItems([item.id]).first)
        #expect(try await store.flashcards(of: copy.id).first?.picture == FlashcardPicture(assetID: staged.id, side: .back))
        try await store.moveToRecentlyDeleted([item.id])
        try await store.deletePermanently([item.id])
        _ = try await store.sweepOrphanAssets(gracePeriod: 0)
        #expect(try await store.assetRecord(staged.id) != nil, "the copy's card still names it")
    }

    /// A library from v29 opens at v30 with the two columns and nothing else
    /// changed: the same triggers and indexes, its card with no picture.
    @Test func aLibraryFromV29OpensWithItsTriggersAndIndexesAsTheyWere() async throws {
        let dir = TempDirectory()
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 29 { try raw.execute(migration.sql) }
        try raw.setUserVersion(29)
        try raw.execute("""
            INSERT INTO items (id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version)
                VALUES ('notebook', 'notebook', 'Biology', NULL, 0, 1, 1, NULL, 1);
            INSERT INTO flashcards (item_id, id, front, back, created_at, modified_at) VALUES ('notebook', 'card-1', 'Q', 'A', 1, 1);
            """)
        let triggers = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        let indexes = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
        raw.close()
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(try await store.testAllTriggerNames().subtracting(LaterTriggers.after(29)) == triggers)
        #expect(try await store.testAllIndexNames() == indexes)
        let item = ItemID(rawValue: "notebook")
        let card = try #require(try await store.flashcards(of: item).first)
        #expect(card.front == "Q" && card.picture == nil)
        try await store.updateFlashcard(card.id, of: item, front: "Q", back: "A", picture: .staged(try stagedPicture(store), .front))
        #expect(try await store.flashcards(of: item).first?.picture?.side == .front)
    }

    // MARK: - The library's Flashcards

    /// Every card of the notebooks not binned, each deck's oldest first; the
    /// decks with cards by name, whatever their case; a binned notebook and
    /// one without cards left out.
    @Test func theLibrarysCardsLeaveOutBinnedNotebooks() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let biology = try await notebook(store, name: "biology")
        let art = try await notebook(store, name: "Art")
        let binned = try await notebook(store, name: "Chemistry")
        _ = try await notebook(store, name: "Diary")
        let first = try await store.addFlashcard(front: "Cell", back: "", to: biology.id)
        let second = try await store.addFlashcard(front: "Osmosis", back: "", to: biology.id)
        let drawn = try await store.addFlashcard(front: "Perspective", back: "", to: art.id)
        _ = try await store.addFlashcard(front: "Gone", back: "", to: binned.id)
        try await store.moveToRecentlyDeleted([binned.id])

        let all = try await store.allFlashcards()
        #expect(Set(all.map(\.id)) == [first.id, second.id, drawn.id])
        let biologyCards = all.filter { $0.itemID == biology.id }
        #expect(biologyCards.map(\.front) == ["Cell", "Osmosis"], "each deck oldest first")
        #expect(all.first { $0.id == drawn.id }?.itemID == art.id, "each card knows its notebook")
        let decks = try await store.flashcardDecks()
        #expect(decks.map(\.name) == ["Art", "biology"])
        #expect(decks.map(\.id) == [art.id, biology.id])

        try await store.restore([binned.id])
        #expect(try await store.flashcardDecks().map(\.name) == ["Art", "biology", "Chemistry"], "restored, listed again")
    }
}
