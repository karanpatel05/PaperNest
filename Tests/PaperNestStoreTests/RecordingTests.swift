import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// Audio recorded in a notebook or document: schema v24 and its calls.
@Suite struct RecordingTests {
    /// The triggers v25 adds so recordings sync. Tests of older migrations
    /// that pin a library's triggers allow for exactly these.
    static let syncTriggers: Set<String> = ["sync_recordings_insert", "sync_recordings_update", "sync_recordings_delete",
                                            "sync_recordings_asset_insert"]

    private func notebook(_ store: LibraryStore, name: String = "Lectures") async throws -> LibraryItem {
        try await store.createItem(kind: .notebook, name: name,
                                   pages: [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))],
                                   assets: [])
    }

    private func audio(_ tag: String = UUID().uuidString) -> Data { Data("not really AAC \(tag)".utf8) }

    @Test func aRecordingIsKeptListedAndItsAudioIsThere() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        #expect(try await store.recordings(of: item.id).isEmpty)
        let bytes = audio("first")
        let first = try await store.addRecording(bytes, duration: 12.5, named: "Recording 1", to: item.id)
        let second = try await store.addRecording(audio("second"), duration: 3, named: "Recording 2", to: item.id)
        let listed = try await store.recordings(of: item.id)
        #expect(listed.map(\.id) == [first.id, second.id], "oldest first")
        #expect(listed.first?.name == "Recording 1")
        #expect(listed.first?.duration == 12.5)
        #expect(try Data(contentsOf: try await store.audioURL(of: first)) == bytes)
    }

    /// When it began is kept: it ties the recording to the ink written while
    /// it ran.
    @Test func whenItBeganIsKept() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let began = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let recording = try await store.addRecording(audio(), duration: 30, named: "Recording 1", startedAt: began, to: item.id)
        #expect(recording.createdAt == began)
        #expect(try await store.recordings(of: item.id).first?.createdAt == began)
    }

    @Test func itIsThereAfterReopening() async throws {
        let dir = TempDirectory()
        let item: LibraryItem
        do {
            let store = try LibraryStore(directory: dir.url)
            item = try await notebook(store)
            _ = try await store.addRecording(audio(), duration: 4, named: "Recording 1", to: item.id)
        }
        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.recordings(of: item.id).count == 1)
    }

    /// Recording is not editing a page: Recent does not move.
    @Test func recordingIsNotAnEdit() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let before = try #require(try await store.item(item.id))
        _ = try await store.addRecording(audio(), duration: 4, named: "Recording 1", to: item.id)
        #expect(try await store.item(item.id) == before)
    }

    @Test func onlyADocumentOrNotebookInTheLibraryTakesOne() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let fileAsset = try store.assets.store(Data("song \(UUID().uuidString)".utf8), kind: .file, originalFilename: "a.m4a")
        let file = try await store.createFileItem(named: "Song", asset: fileAsset, uti: "com.apple.m4a-audio", originalFilename: "a.m4a")
        await #expect(throws: StoreError.itemNotFound) {
            _ = try await store.addRecording(audio(), duration: 1, named: "R", to: file.id)
        }
        await #expect(throws: StoreError.itemNotFound) {
            _ = try await store.addRecording(audio(), duration: 1, named: "R", to: ItemID.make())
        }
        let item = try await notebook(store)
        try await store.moveToRecentlyDeleted([item.id])
        await #expect(throws: StoreError.itemNotFound) {
            _ = try await store.addRecording(audio(), duration: 1, named: "R", to: item.id)
        }
    }

    /// Deleting a recording deletes its audio; the launch sweep never takes
    /// the audio of one that is kept.
    @Test func deletingARecordingLetsItsAudioGoAndTheSweepKeepsTheRest() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let kept = try await store.addRecording(audio("kept"), duration: 2, named: "Kept", to: item.id)
        let gone = try await store.addRecording(audio("gone"), duration: 2, named: "Gone", to: item.id)
        let keptURL = try await store.audioURL(of: kept)
        let goneURL = try await store.audioURL(of: gone)
        try await store.deleteRecording(gone.id, of: item.id)
        #expect(try await store.recordings(of: item.id).map(\.id) == [kept.id])
        #expect(!FileManager.default.fileExists(atPath: goneURL.path), "the deleted recording's audio is gone")
        _ = try await store.sweepOrphanAssets(gracePeriod: 0)
        #expect(FileManager.default.fileExists(atPath: keptURL.path), "the sweep took a kept recording's audio")
        await #expect(throws: StoreError.itemNotFound) { try await store.deleteRecording(gone.id, of: item.id) }
    }

    /// Kept through Recently Deleted; gone, audio and all, when the item is
    /// deleted for good.
    @Test func itGoesWithItsItem() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await notebook(store)
        let recording = try await store.addRecording(audio(), duration: 2, named: "Recording 1", to: item.id)
        let url = try await store.audioURL(of: recording)
        try await store.moveToRecentlyDeleted([item.id])
        try await store.restore([item.id])
        #expect(try await store.recordings(of: item.id).count == 1)
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.deletePermanently([item.id]) == 1)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.query("SELECT COUNT(*) FROM recordings") { $0.int64(0) }.first == 0)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// Not synced yet, pinned: with sync on, recording and deleting queue
    /// nothing for iCloud.
    @Test func aRecordingIsQueuedForICloudAfterItsAudio() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let item = try await notebook(store)
        let queued = try await store.testQueuedForSync()
        let recording = try await store.addRecording(audio(), duration: 2, named: "Recording 1", to: item.id)
        let added = try await store.testQueuedForSync().filter { !queued.contains($0) }
        #expect(added.count == 1 && added.first?.hasPrefix("recording \(recording.id.rawValue) save ") == true, "\(added)")
        #expect(try await store.syncAssetBlocksSending(recording.assetID), "its audio goes up before it")
        #expect(try await !store.audioIsOnlyInICloud(recording), "made here, so its audio is here")
        // Never sent: deleting it only takes it off the queue.
        try await store.deleteRecording(recording.id, of: item.id)
        #expect(try await store.testQueuedForSync() == queued)
    }

    /// A library as v24 left it, built from the migrations up to v24 so a
    /// later migration finds what it expects (setting a current library's
    /// version back made v26 add its columns twice): a notebook, its
    /// recording and the audio's row, no trigger watching recordings, none
    /// queued. `syncOn` says whether it was already syncing.
    private func libraryFromV24(at url: URL, syncOn: Bool) throws -> String {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let raw = try SQLiteDatabase(path: url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 24 { try raw.execute(migration.sql) }
        try raw.setUserVersion(24)
        let audio = String(repeating: "c", count: 64)
        try raw.execute("""
            UPDATE sync_control SET enabled = \(syncOn ? 1 : 0);
            INSERT INTO items (id, kind, name, folder_id, is_favorite, created_at, modified_at, deleted_at, schema_version)
                VALUES ('notebook', 'notebook', 'Lectures', NULL, 0, 1, 1, NULL, 1);
            INSERT INTO assets (id, kind, byte_count, original_filename, availability, created_at)
                VALUES ('\(audio)', 'file', 12, NULL, 'local', 1);
            INSERT INTO recordings (item_id, id, asset_id, name, duration, created_at)
                VALUES ('notebook', 'recording-1', '\(audio)', 'Recording 1', 2, 1);
            """)
        #expect(try raw.query("SELECT count(*) FROM sync_outbox WHERE record_type = 'recording'") { $0.int(0) } == [0])
        raw.close()
        return "recording-1"
    }

    /// Already syncing when v25 arrives: no trigger saw its recordings and the
    /// full reconcile only runs when sync is turned on, so v25 queues them.
    @Test func recordingsKeptUnderV24AreQueuedWhenSyncWasOn() async throws {
        let dir = TempDirectory()
        let recording = try libraryFromV24(at: dir.url, syncOn: true)
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        let queued = try await store.testQueuedForSync().filter { $0.hasPrefix("recording ") }
        #expect(queued.count == 1 && queued.first?.hasPrefix("recording \(recording) save ") == true, "\(queued)")
    }

    /// Not syncing: v25 queues nothing, and turning sync on queues them.
    @Test func recordingsKeptUnderV24WaitForSyncToBeTurnedOn() async throws {
        let dir = TempDirectory()
        let recording = try libraryFromV24(at: dir.url, syncOn: false)
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.testQueuedForSync().isEmpty)
        try await store.syncSetEnabled(true)
        #expect(try await store.testQueuedForSync().contains { $0.hasPrefix("recording \(recording) save ") })
    }

    @Test func aNewLibraryHasTheTable() throws {
        let dir = TempDirectory()
        _ = try LibraryStore(directory: dir.url)
        #expect(Schema.latestVersion >= 24)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.userVersion == Schema.latestVersion)
        #expect(try raw.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'recordings'") { $0.text(0) } == ["recordings"])
    }
}
