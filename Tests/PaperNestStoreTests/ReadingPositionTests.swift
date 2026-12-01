import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// The page a document or notebook was last read at: schema v23 and its two
/// calls.
@Suite struct ReadingPositionTests {
    private func document(_ store: LibraryStore, pages count: Int = 3) async throws -> (LibraryItem, [Page]) {
        let asset = try store.assets.store(Data("%PDF-reading \(UUID().uuidString)".utf8), kind: .pdf, originalFilename: "r.pdf")
        let item = try await store.createItem(kind: .document, name: "Report", pages: samplePages(asset, count: count), assets: [asset])
        return (item, try await store.pages(of: item.id))
    }

    @Test func aPageIsKeptReplacedAndForgotten() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (item, pages) = try await document(store)
        #expect(try await store.readingPosition(of: item.id) == nil)
        try await store.setReadingPosition(pages[2].id, of: item.id)
        #expect(try await store.readingPosition(of: item.id) == pages[2].id)
        try await store.setReadingPosition(pages[1].id, of: item.id)
        #expect(try await store.readingPosition(of: item.id) == pages[1].id)
        try await store.setReadingPosition(nil, of: item.id)
        #expect(try await store.readingPosition(of: item.id) == nil)
    }

    @Test func itIsThereAfterReopening() async throws {
        let dir = TempDirectory()
        let item: LibraryItem
        let pages: [Page]
        do {
            let store = try LibraryStore(directory: dir.url)
            (item, pages) = try await document(store)
            try await store.setReadingPosition(pages[2].id, of: item.id)
        }
        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.readingPosition(of: item.id) == pages[2].id)
    }

    /// Reading is not editing: Recent does not move.
    @Test func keepingAPageIsNotAnEdit() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (item, pages) = try await document(store)
        let before = try #require(try await store.item(item.id))
        try await store.setReadingPosition(pages[1].id, of: item.id)
        let after = try #require(try await store.item(item.id))
        #expect(after.modifiedAt == before.modifiedAt)
        #expect(after == before, "nothing about the item changes")
    }

    @Test func onlyADocumentsOwnPageInTheLibraryIsTaken() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (item, pages) = try await document(store)
        let (other, otherPages) = try await document(store)
        await #expect(throws: StoreError.pageNotFound) { try await store.setReadingPosition(otherPages[0].id, of: item.id) }
        await #expect(throws: StoreError.pageNotFound) { try await store.setReadingPosition(PageID.make(), of: item.id) }
        await #expect(throws: StoreError.itemNotFound) { try await store.setReadingPosition(pages[0].id, of: ItemID.make()) }
        let fileAsset = try store.assets.store(Data("audio \(UUID().uuidString)".utf8), kind: .file, originalFilename: "a.m4a")
        let file = try await store.createFileItem(named: "Walk", asset: fileAsset, uti: "com.apple.m4a-audio", originalFilename: "a.m4a")
        await #expect(throws: StoreError.itemNotFound) { try await store.setReadingPosition(pages[0].id, of: file.id) }
        try await store.moveToRecentlyDeleted([other.id])
        await #expect(throws: StoreError.itemNotFound) { try await store.setReadingPosition(otherPages[0].id, of: other.id) }
    }

    /// A page that has gone is not offered: the document opens at its first.
    @Test func aDeletedPageIsNoPosition() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (item, pages) = try await document(store)
        try await store.setReadingPosition(pages[2].id, of: item.id)
        _ = try await store.deletePages([pages[2].id])
        #expect(try await store.readingPosition(of: item.id) == nil)
    }

    /// Kept while the item is in Recently Deleted; gone with it when it is
    /// deleted for good.
    @Test func itGoesWithItsItem() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (item, pages) = try await document(store)
        try await store.setReadingPosition(pages[1].id, of: item.id)
        try await store.moveToRecentlyDeleted([item.id])
        try await store.restore([item.id])
        #expect(try await store.readingPosition(of: item.id) == pages[1].id)
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.deletePermanently([item.id]) == 1)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.query("SELECT COUNT(*) FROM reading_positions") { $0.int64(0) }.first == 0)
    }

    /// The decision, pinned: with sync on, where a document was left queues
    /// nothing for iCloud, not itself and not its item.
    @Test func positionsAreNotSentToICloud() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let (item, pages) = try await document(store)
        let queued = try await store.testQueuedForSync()
        try await store.setReadingPosition(pages[2].id, of: item.id)
        try await store.setReadingPosition(nil, of: item.id)
        #expect(try await store.testQueuedForSync() == queued)
    }

    /// A new library has the table, at v23 or later.
    @Test func aNewLibraryHasTheTable() throws {
        let dir = TempDirectory()
        _ = try LibraryStore(directory: dir.url)
        #expect(Schema.latestVersion >= 23)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.userVersion == Schema.latestVersion)
        #expect(try raw.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'reading_positions'") { $0.text(0) } == ["reading_positions"])
    }
}
