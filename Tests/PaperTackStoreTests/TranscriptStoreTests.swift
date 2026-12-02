import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Transcripts of audio and video file items: schema v22 and its four calls.
@Suite struct TranscriptStoreTests {
    private func fileItem(_ store: LibraryStore, name: String = "Memo") async throws -> LibraryItem {
        let asset = try store.assets.store(Data("not really audio \(UUID().uuidString)".utf8), kind: .file,
                                           originalFilename: "\(name).m4a")
        return try await store.createFileItem(named: name, asset: asset, uti: "com.apple.m4a-audio",
                                              originalFilename: "\(name).m4a")
    }

    private let sample = Transcript(locale: "en_US", lines: [
        TranscriptLine(start: 0, end: 1.6, text: "The quarterly report is ready."),
        TranscriptLine(start: 1.6, end: 3.9, text: "Please review the budget before Friday."),
    ], createdAt: Date(timeIntervalSinceReferenceDate: 1_000), modifiedAt: Date(timeIntervalSinceReferenceDate: 1_000))

    @Test func aTranscriptIsKeptReplacedAndDeleted() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await fileItem(store)
        #expect(try await store.transcript(of: item.id) == nil)
        try await store.saveTranscript(sample, for: item.id)
        #expect(try await store.transcript(of: item.id) == sample)
        var again = sample
        again.locale = "fr_FR"
        again.lines = [TranscriptLine(start: 0, end: 2, text: "Le rapport est prêt.")]
        try await store.saveTranscript(again, for: item.id)
        #expect(try await store.transcript(of: item.id) == again, "not replaced")
        try await store.deleteTranscript(of: item.id)
        #expect(try await store.transcript(of: item.id) == nil)
        try await store.deleteTranscript(of: item.id)
    }

    @Test func itIsThereAfterReopening() async throws {
        let dir = TempDirectory()
        let item: LibraryItem
        do {
            let store = try LibraryStore(directory: dir.url)
            item = try await fileItem(store)
            try await store.saveTranscript(sample, for: item.id)
        }
        #expect(try await LibraryStore(directory: dir.url).transcript(of: item.id) == sample)
    }

    /// A corrected line is kept, tidied, and the transcript says it was edited.
    @Test func aLineIsCorrected() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await fileItem(store)
        try await store.saveTranscript(sample, for: item.id)
        let changed = try await store.setTranscriptLine(1, to: "  Please check the budget by Friday. \n", of: item.id)
        #expect(changed.lines[1].text == "Please check the budget by Friday.")
        #expect(changed.lines[1].start == 1.6 && changed.lines[0] == sample.lines[0])
        #expect(changed.edited && changed.modifiedAt > sample.modifiedAt)
        #expect(try await store.transcript(of: item.id) == changed, "the correction is not on disk")
        await #expect(throws: StoreError.itemNotFound) { try await store.setTranscriptLine(5, to: "x", of: item.id) }
    }

    @Test func onlyAFileInTheLibraryTakesOne() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try store.assets.store(Data("%PDF-transcript".utf8), kind: .pdf, originalFilename: "a.pdf")
        let document = try await store.createItem(kind: .document, name: "Report",
                                                  pages: samplePages(asset, count: 1), assets: [asset])
        await #expect(throws: StoreError.itemNotFound) { try await store.saveTranscript(sample, for: document.id) }
        await #expect(throws: StoreError.itemNotFound) { try await store.saveTranscript(sample, for: ItemID.make()) }
        let item = try await fileItem(store)
        try await store.moveToRecentlyDeleted([item.id])
        await #expect(throws: StoreError.itemNotFound) { try await store.saveTranscript(sample, for: item.id) }
    }

    /// Transcribing is not editing the file: Recent does not move.
    @Test func keepingATranscriptIsNotAnEdit() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await fileItem(store)
        let before = try #require(try await store.item(item.id))
        try await store.saveTranscript(sample, for: item.id)
        try await store.setTranscriptLine(0, to: "Changed.", of: item.id)
        #expect(try #require(try await store.item(item.id)).modifiedAt == before.modifiedAt)
    }

    @Test func itGoesWithItsItem() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await fileItem(store)
        try await store.saveTranscript(sample, for: item.id)
        try await store.moveToRecentlyDeleted([item.id])
        try await store.restore([item.id])
        #expect(try await store.transcript(of: item.id) == sample)
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.deletePermanently([item.id]) == 1)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.query("SELECT COUNT(*) FROM transcripts") { $0.int64(0) }.first == 0)
    }

    /// The decision, pinned: with sync on, a transcript queues nothing.
    @Test func transcriptsAreNotSentToICloud() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        try await store.syncSetEnabled(true)
        let item = try await fileItem(store)
        let queued = try await store.testQueuedForSync()
        try await store.saveTranscript(sample, for: item.id)
        try await store.setTranscriptLine(0, to: "Changed.", of: item.id)
        try await store.deleteTranscript(of: item.id)
        #expect(try await store.testQueuedForSync() == queued)
    }

    @Test func aNewLibraryHasTheTable() throws {
        let dir = TempDirectory()
        _ = try LibraryStore(directory: dir.url)
        #expect(Schema.latestVersion >= 22)
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        #expect(try raw.userVersion == Schema.latestVersion)
        #expect(try raw.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'transcripts'") { $0.text(0) } == ["transcripts"])
    }
}
