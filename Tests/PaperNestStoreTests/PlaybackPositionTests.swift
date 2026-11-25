import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// Where an audio or video file item was left: schema v21 and its two calls.
@Suite struct PlaybackPositionTests {
    private func fileItem(_ store: LibraryStore, name: String = "Walk") async throws -> LibraryItem {
        let asset = try store.assets.store(Data("not really audio \(UUID().uuidString)".utf8), kind: .file,
                                           originalFilename: "\(name).m4a")
        return try await store.createFileItem(named: name, asset: asset, uti: "com.apple.m4a-audio",
                                              originalFilename: "\(name).m4a")
    }

    @Test func aPositionIsKeptReplacedAndForgotten() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await fileItem(store)
        #expect(try await store.playbackPosition(of: item.id) == nil)
        try await store.setPlaybackPosition(42.5, of: item.id)
        #expect(try await store.playbackPosition(of: item.id) == 42.5)
        try await store.setPlaybackPosition(90, of: item.id)
        #expect(try await store.playbackPosition(of: item.id) == 90)
        try await store.setPlaybackPosition(nil, of: item.id)
        #expect(try await store.playbackPosition(of: item.id) == nil)
        try await store.setPlaybackPosition(12, of: item.id)
        try await store.setPlaybackPosition(.nan, of: item.id)
        #expect(try await store.playbackPosition(of: item.id) == nil, "a time that is not a time is kept")
    }

    /// It survives the library being closed and opened again.
    @Test func itIsThereAfterReopening() async throws {
        let dir = TempDirectory()
        let item: LibraryItem
        do {
            let store = try LibraryStore(directory: dir.url)
            item = try await fileItem(store)
            try await store.setPlaybackPosition(61, of: item.id)
        }
        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.playbackPosition(of: item.id) == 61)
    }

    /// Listening is not editing: Recent does not move.
    @Test func keepingAPositionIsNotAnEdit() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await fileItem(store)
        let before = try #require(try await store.item(item.id))
        try await store.setPlaybackPosition(30, of: item.id)
        let after = try #require(try await store.item(item.id))
        #expect(after.modifiedAt == before.modifiedAt)
    }

    @Test func onlyAFileInTheLibraryTakesOne() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try store.assets.store(Data("%PDF-position".utf8), kind: .pdf, originalFilename: "a.pdf")
        let document = try await store.createItem(kind: .document, name: "Report",
                                                  pages: samplePages(asset, count: 1), assets: [asset])
        await #expect(throws: StoreError.itemNotFound) { try await store.setPlaybackPosition(5, of: document.id) }
        await #expect(throws: StoreError.itemNotFound) { try await store.setPlaybackPosition(5, of: ItemID.make()) }
        let item = try await fileItem(store)
        try await store.moveToRecentlyDeleted([item.id])
        await #expect(throws: StoreError.itemNotFound) { try await store.setPlaybackPosition(5, of: item.id) }
    }

    /// Kept while the item is in Recently Deleted; gone with it when it is
    /// deleted for good.
    @Test func itGoesWithItsItem() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await fileItem(store)
        try await store.setPlaybackPosition(75, of: item.id)
        try await store.moveToRecentlyDeleted([item.id])
        try await store.restore([item.id])
        #expect(try await store.playbackPosition(of: item.id) == 75)
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.deletePermanently([item.id]) == 1)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.query("SELECT COUNT(*) FROM playback_positions") { $0.int64(0) }.first == 0)
    }

    /// The decision, pinned: with sync on, where a file was left queues
    /// nothing for iCloud, not itself and not its item.
    @Test func positionsAreNotSentToICloud() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let item = try await fileItem(store)
        let queued = try await store.testQueuedForSync()
        try await store.setPlaybackPosition(64, of: item.id)
        try await store.setPlaybackPosition(nil, of: item.id)
        #expect(try await store.testQueuedForSync() == queued)
    }

    /// A new library has the table, at v21 or later.
    @Test func aNewLibraryHasTheTable() throws {
        let dir = TempDirectory()
        _ = try LibraryStore(directory: dir.url)
        #expect(Schema.latestVersion >= 21)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.userVersion == Schema.latestVersion)
        #expect(try raw.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'playback_positions'") { $0.text(0) } == ["playback_positions"])
    }
}
