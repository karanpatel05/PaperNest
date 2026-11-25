import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// Recordings found by what was said in them: a transcript's words in the
/// search index, kept up to date as it is corrected or deleted.
@Suite struct TranscriptSearchTests {
    private func recording(_ store: LibraryStore, name: String = "Budget memo") async throws -> LibraryItem {
        let asset = try store.assets.store(Data("not really audio \(UUID().uuidString)".utf8), kind: .file,
                                           originalFilename: "\(name).m4a")
        return try await store.createFileItem(named: name, asset: asset, uti: "com.apple.m4a-audio",
                                              originalFilename: "\(name).m4a")
    }

    private let said = Transcript(locale: "en_US", lines: [
        TranscriptLine(start: 0, end: 4, text: "The quarterly report is ready."),
        TranscriptLine(start: 5, end: 9, text: "Please review the figures."),
        TranscriptLine(start: 12, end: 16, text: "See you on Friday at the café."),
    ])

    @Test func aWordOnlySaidFindsTheRecordingAndWhen() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await recording(store)
        #expect(try await store.search("figures").isEmpty)
        try await store.saveTranscript(said, for: item.id)
        #expect(try await store.search("figures") == [item.id])
        let hits = try await store.searchHits("figures")
        #expect(hits.count == 1)
        let hit = try #require(hits.first)
        #expect(hit.source == .spoken && hit.itemID == item.id && hit.pageID == nil)
        #expect(hit.time == 5, "said at 0:05, not \(hit.time ?? -1)")
        #expect(hit.snippet.runs.contains { $0.isMatch && $0.text.lowercased() == "figures" })
    }

    /// Letter case, accents and the start of a word, as every search.
    @Test func caseAccentsAndPrefixesMatch() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await recording(store)
        try await store.saveTranscript(said, for: item.id)
        #expect(try await store.searchHits("FRIDAY").first?.time == 12)
        #expect(try await store.searchHits("cafe").first?.time == 12)
        #expect(try await store.searchHits("quart").first?.time == 0)
    }

    @Test func aCorrectionIsFoundAndTheOldWordsAreNot() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await recording(store)
        try await store.saveTranscript(said, for: item.id)
        try await store.setTranscriptLine(1, to: "Please review the budget numbers.", of: item.id)
        #expect(try await store.search("figures").isEmpty, "the corrected-away word still finds it")
        #expect(try await store.searchHits("numbers").first?.time == 5)
    }

    /// Deleting the transcript takes its words out; the name still finds it.
    @Test func deletingTheTranscriptTakesItsWordsOut() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await recording(store)
        try await store.saveTranscript(said, for: item.id)
        try await store.deleteTranscript(of: item.id)
        #expect(try await store.search("quarterly").isEmpty)
        #expect(try await store.search("memo") == [item.id])
        #expect(try await store.searchHits("memo").map(\.source) == [.title])
    }

    @Test func aRecordingInRecentlyDeletedIsNotFound() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let item = try await recording(store)
        try await store.saveTranscript(said, for: item.id)
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.search("quarterly").isEmpty)
        try await store.restore([item.id])
        #expect(try await store.search("quarterly") == [item.id])
    }

    /// Narrowed to the recordings on screen, like page hits.
    @Test func onlyTheRecordingsAskedAbout() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let first = try await recording(store, name: "First")
        let second = try await recording(store, name: "Second")
        try await store.saveTranscript(said, for: first.id)
        try await store.saveTranscript(said, for: second.id)
        #expect(Set(try await store.searchHits("figures").map(\.itemID)) == [first.id, second.id])
        #expect(try await store.searchHits("figures", among: [second.id]).map(\.itemID) == [second.id])
    }
}
