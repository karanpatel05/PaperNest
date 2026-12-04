import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Read Only remembered per document: schema v31 and its two calls.
@Suite struct ReadOnlyItemTests {
    private func document(_ store: LibraryStore) async throws -> LibraryItem {
        let asset = try store.assets.store(Data("%PDF-read-only \(UUID().uuidString)".utf8), kind: .pdf, originalFilename: "r.pdf")
        return try await store.createItem(kind: .document, name: "Report", pages: samplePages(asset, count: 2), assets: [asset])
    }

    @Test func aDocumentIsMadeReadOnlyAndAllowedEditingAgain() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await document(store)
        #expect(try await !store.isReadOnly(item.id), "a document opens for editing until it is locked")
        try await store.setReadOnly(true, for: item.id)
        #expect(try await store.isReadOnly(item.id))
        try await store.setReadOnly(true, for: item.id)
        #expect(try await store.isReadOnly(item.id), "locking twice is still locked")
        try await store.setReadOnly(false, for: item.id)
        #expect(try await !store.isReadOnly(item.id))
        try await store.setReadOnly(false, for: item.id)
        #expect(try await !store.isReadOnly(item.id), "allowing editing twice is still editable")
    }

    @Test func aNotebookIsKeptReadOnlyToo() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let notebook = try await store.createItem(kind: .notebook, name: "Lectures", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined)),
        ], assets: [])
        try await store.setReadOnly(true, for: notebook.id)
        #expect(try await store.isReadOnly(notebook.id))
    }

    @Test func itIsThereAfterReopening() async throws {
        let dir = TempDirectory()
        let item: LibraryItem
        let other: LibraryItem
        do {
            let store = try LibraryStore(directory: dir.url)
            item = try await document(store)
            other = try await document(store)
            try await store.setReadOnly(true, for: item.id)
        }
        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.isReadOnly(item.id))
        #expect(try await !reopened.isReadOnly(other.id), "only the document left read only")
    }

    /// Locking is not editing: Recent does not move, nothing about the item
    /// changes.
    @Test func lockingIsNotAnEdit() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await document(store)
        let before = try #require(try await store.item(item.id))
        try await store.setReadOnly(true, for: item.id)
        #expect(try await store.item(item.id) == before)
        try await store.setReadOnly(false, for: item.id)
        #expect(try await store.item(item.id) == before)
    }

    @Test func onlyADocumentOrNotebookInTheLibraryIsTaken() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let binned = try await document(store)
        await #expect(throws: StoreError.itemNotFound) { try await store.setReadOnly(true, for: ItemID.make()) }
        let fileAsset = try store.assets.store(Data("audio \(UUID().uuidString)".utf8), kind: .file, originalFilename: "a.m4a")
        let file = try await store.createFileItem(named: "Walk", asset: fileAsset, uti: "com.apple.m4a-audio", originalFilename: "a.m4a")
        await #expect(throws: StoreError.itemNotFound) { try await store.setReadOnly(true, for: file.id) }
        try await store.moveToRecentlyDeleted([binned.id])
        await #expect(throws: StoreError.itemNotFound) { try await store.setReadOnly(true, for: binned.id) }
        #expect(try await !store.isReadOnly(ItemID.make()), "an unknown item is not read only")
        #expect(try await !store.isReadOnly(file.id))
    }

    /// Kept while the item is in Recently Deleted; gone with it when it is
    /// deleted for good.
    @Test func itGoesWithItsItem() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await document(store)
        try await store.setReadOnly(true, for: item.id)
        try await store.moveToRecentlyDeleted([item.id])
        try await store.restore([item.id])
        #expect(try await store.isReadOnly(item.id), "restored as it was left")
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.deletePermanently([item.id]) == 1)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.query("SELECT COUNT(*) FROM read_only_items") { $0.int64(0) }.first == 0)
    }

    /// The decision, pinned: Duplicate's copy opens for editing; the
    /// original stays read only.
    @Test func aDuplicateOpensForEditing() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await document(store)
        try await store.setReadOnly(true, for: item.id)
        let copy = try #require(try await store.duplicateItems([item.id]).first)
        #expect(try await !store.isReadOnly(copy.id))
        #expect(try await store.isReadOnly(item.id))
    }

    /// The decision, pinned: with sync on, Read Only queues nothing for
    /// iCloud, not itself and not its item.
    @Test func readOnlyIsNotSentToICloud() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let item = try await document(store)
        let queued = try await store.testQueuedForSync()
        try await store.setReadOnly(true, for: item.id)
        try await store.setReadOnly(false, for: item.id)
        try await store.setReadOnly(true, for: item.id)
        #expect(try await store.testQueuedForSync() == queued)
    }

    /// A new library has the table, at v31 or later.
    @Test func aNewLibraryHasTheTable() throws {
        let dir = TempDirectory()
        _ = try LibraryStore(directory: dir.url)
        #expect(Schema.latestVersion >= 31)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.userVersion == Schema.latestVersion)
        #expect(try raw.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'read_only_items'") { $0.text(0) } == ["read_only_items"])
    }

    /// A library from v30 opens at v31 with the table and nothing else
    /// changed: the same triggers and indexes, its document for editing.
    @Test func aLibraryFromV30OpensWithItsTriggersAndIndexesAsTheyWere() async throws {
        let dir = TempDirectory()
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 30 { try raw.execute(migration.sql) }
        try raw.setUserVersion(30)
        try raw.execute("""
            INSERT INTO items (id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version)
                VALUES ('notebook', 'notebook', 'Biology', NULL, 0, 1, 1, NULL, 1);
            """)
        let triggers = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        let indexes = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
        raw.close()
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(try await store.testAllTriggerNames().subtracting(LaterTriggers.after(30)) == triggers)
        #expect(try await store.testAllIndexNames() == indexes)
        let item = ItemID(rawValue: "notebook")
        #expect(try await !store.isReadOnly(item))
        try await store.setReadOnly(true, for: item)
        #expect(try await store.isReadOnly(item))
    }

    // MARK: - Locked from outside the editor too (owner, 2026-12-03)

    /// Read only, the document keeps its name and its cards wherever the
    /// change is asked from; a card is still studied. Allowed editing, each
    /// works again.
    @Test func aReadOnlyDocumentKeepsItsNameAndCards() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await document(store)
        let card = try await store.addFlashcard(front: "Cell", back: "Unit of life", to: item.id)
        try await store.setReadOnly(true, for: item.id)

        await #expect(throws: StoreError.readOnly) { try await store.rename(item.id, to: "Renamed") }
        await #expect(throws: StoreError.readOnly) { try await store.addFlashcard(front: "Osmosis", back: "", to: item.id) }
        await #expect(throws: StoreError.readOnly) {
            try await store.updateFlashcard(card.id, of: item.id, front: "Cell", back: "Changed")
        }
        await #expect(throws: StoreError.readOnly) { try await store.deleteFlashcard(card.id, of: item.id) }
        #expect(try await store.item(item.id)?.name == "Report")
        let kept = try await store.flashcards(of: item.id)
        #expect(kept.map(\.id) == [card.id] && kept.first?.back == "Unit of life")
        _ = try await store.reviewFlashcard(card.id, of: item.id, grade: .good)
        #expect(try await store.flashcards(of: item.id).first?.schedule.reviews == 1, "studying is not changing it")

        try await store.setReadOnly(false, for: item.id)
        #expect(try await store.rename(item.id, to: "Renamed").name == "Renamed")
        try await store.updateFlashcard(card.id, of: item.id, front: "Cell", back: "Changed")
        _ = try await store.addFlashcard(front: "Osmosis", back: "", to: item.id)
        try await store.deleteFlashcard(card.id, of: item.id)
        #expect(try await store.flashcards(of: item.id).map(\.front) == ["Osmosis"])
    }

    /// Organising is not changing it (the PM's call): Favorite, a colour
    /// label, a folder and Recently Deleted stay allowed while it is read
    /// only; restored, it is read only still.
    @Test func organisingAReadOnlyDocumentIsAllowed() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await document(store)
        let folder = try await store.createFolder(named: "Kept")
        try await store.setReadOnly(true, for: item.id)
        try await store.setFavorite(item.id, true)
        try await store.setColorLabel(.red, for: [item.id])
        try await store.move([item.id], to: folder.id)
        let organised = try #require(try await store.item(item.id))
        #expect(organised.isFavorite && organised.colorLabel == .red && organised.folderID == folder.id)
        try await store.moveToRecentlyDeleted([item.id])
        try await store.restore([item.id])
        #expect(try await store.isReadOnly(item.id))
    }

    /// The library's list says which documents are read only, so it can
    /// leave Rename out for them.
    @Test func theLibrarysListSaysWhichAreReadOnly() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let locked = try await document(store)
        let open = try await document(store)
        try await store.setReadOnly(true, for: locked.id)
        let summaries = try await store.items(in: .all)
        #expect(summaries.first { $0.id == locked.id }?.isReadOnly == true)
        #expect(summaries.first { $0.id == open.id }?.isReadOnly == false)
    }
}
