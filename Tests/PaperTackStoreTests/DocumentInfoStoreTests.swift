import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// A document's description (`DocumentInfoStore`, schema v26): kept trimmed,
/// read back after reopening, an edit of the document (its date moves, sync
/// queues it), copied by Duplicate, and nothing set in a library from v25.
@Suite struct DocumentInfoStoreTests {
    private func notebook(_ store: LibraryStore, name: String = "Lease") async throws -> PaperTackCore.LibraryItem {
        try await store.createItem(kind: .notebook, name: name,
                                   pages: [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))],
                                   assets: [])
    }

    @Test func nothingIsSetToBeginWith() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        #expect(try await store.documentInfo(of: item.id).isEmpty)
    }

    @Test func itIsKeptTrimmedAndStaysAfterReopening() async throws {
        let dir = TempDirectory()
        let item: PaperTackCore.LibraryItem
        do {
            let store = try LibraryStore(directory: dir.url)
            item = try await notebook(store)
            let kept = try await store.setDocumentInfo(
                DocumentInfo(title: "  Bail   2026 ", author: "Ana\nRuiz", subject: "   ",
                             keywords: ["lease", " été ", "", "Lease", "a,b"]), of: item.id)
            #expect(kept == DocumentInfo(title: "Bail 2026", author: "Ana Ruiz", keywords: ["lease", "été", "a b"]))
        }
        let store = try LibraryStore(directory: dir.url)
        let read = try await store.documentInfo(of: item.id)
        #expect(read.title == "Bail 2026" && read.author == "Ana Ruiz" && read.subject == nil)
        #expect(read.keywords == ["lease", "été", "a b"])
        #expect(read.keywordLine == "lease, été, a b")

        // Cleared, it is not set again.
        try await store.setDocumentInfo(DocumentInfo(), of: item.id)
        #expect(try await store.documentInfo(of: item.id).isEmpty)
    }

    /// Changing it is editing the document; saving what is there is not.
    @Test func changingItMovesTheDocumentsDateAndSavingTheSameDoesNot() async throws {
        let dir = TempDirectory()
        let clock = TestClock()
        let store = try LibraryStore(directory: dir.url, now: { clock.now })
        let item = try await notebook(store)
        clock.advance(days: 1)
        try await store.setDocumentInfo(DocumentInfo(title: "Bail"), of: item.id)
        let changed = try #require(try await store.item(item.id)).modifiedAt
        #expect(changed == clock.now && changed > item.modifiedAt)
        clock.advance(days: 1)
        try await store.setDocumentInfo(DocumentInfo(title: " Bail "), of: item.id)
        #expect(try await store.item(item.id)?.modifiedAt == changed)
    }

    @Test func anUnknownDocumentIsRefused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        await #expect(throws: StoreError.itemNotFound) { _ = try await store.documentInfo(of: ItemID(rawValue: "nope")) }
        await #expect(throws: StoreError.itemNotFound) {
            try await store.setDocumentInfo(DocumentInfo(title: "X"), of: ItemID(rawValue: "nope"))
        }
    }

    @Test func aDuplicateKeepsIt() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let info = DocumentInfo(title: "Bail", author: "Ana", subject: "Lease", keywords: ["one", "two"])
        try await store.setDocumentInfo(info, of: item.id)
        let copy = try #require(try await store.duplicateItems([item.id]).first)
        #expect(copy.id != item.id)
        #expect(try await store.documentInfo(of: copy.id) == info)
    }

    @Test func withSyncOnChangingItQueuesTheDocument() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let item = try await notebook(store)
        let before = try await store.testQueuedForSync()
        try await store.setDocumentInfo(DocumentInfo(author: "Ana"), of: item.id)
        let added = try await store.testQueuedForSync().filter { !before.contains($0) }
        #expect(added.count == 1 && added.first?.hasPrefix("item \(item.id.rawValue) save ") == true, "\(added)")
    }

    /// A library from v25 opens at v26 with nothing set, and v26 rebuilt
    /// nothing: every trigger is still there.
    @Test func aLibraryFromV25OpensWithNothingSet() async throws {
        let dir = TempDirectory()
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 25 { try raw.execute(migration.sql) }
        try raw.setUserVersion(25)
        try raw.execute("""
            INSERT INTO items (id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version)
            VALUES ('old', 'notebook', 'Old', NULL, 0, 1, 1, NULL, 1)
            """)
        let triggers = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        raw.close()
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        #expect(try await store.documentInfo(of: ItemID(rawValue: "old")).isEmpty)
        #expect(try await store.testAllTriggerNames().subtracting(LaterTriggers.after(25)) == triggers)
        #expect(try await store.integrityCheck().isEmpty)
    }
}
