import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Flashcards in the library (schema v27): kept in the order made, words and
/// study kept apart, gone with their item, copied new by Duplicate, nothing
/// sent to iCloud yet, and a library from v26 opening with every trigger and
/// index as it was.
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

    /// Not synced yet: making, studying and deleting cards queue nothing.
    @Test func cardsAreNotSentToICloudYet() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let item = try await notebook(store)
        let queued = try await store.testQueuedForSync()
        let card = try await store.addFlashcard(front: "Q", back: "A", to: item.id)
        try await store.reviewFlashcard(card.id, of: item.id, grade: .good)
        try await store.updateFlashcard(card.id, of: item.id, front: "Q?", back: "A")
        try await store.deleteFlashcard(card.id, of: item.id)
        #expect(try await store.testQueuedForSync() == queued)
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
        #expect(try await store.testAllTriggerNames() == triggers)
        #expect(try await store.testAllIndexNames() == indexes)
        let item = try await notebook(store)
        _ = try await store.addFlashcard(front: "Q", back: "A", to: item.id)
        #expect(try await store.flashcards(of: item.id).count == 1)
    }
}
