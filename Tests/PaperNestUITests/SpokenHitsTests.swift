import Foundation
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// The library's search finding a recording by what was said in it.
@MainActor @Suite(.serialized) struct SpokenHitsTests {
    @Test func searchingFindsARecordingAndWhenItWasSaid() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SpokenHits-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let store = try #require(session.environment?.store)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SpokenSource-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Budget memo.wav")
        try SyntheticDocuments.wavAudio(seconds: 20, sampleRate: 16_000).write(to: source)
        let item = try await FileItemImporter(store: store).importFile(at: source)
        try await store.saveTranscript(Transcript(locale: "en_US", lines: [
            TranscriptLine(start: 0, end: 4, text: "The quarterly report is ready."),
            TranscriptLine(start: 5, end: 9, text: "Please review the figures."),
        ]), for: item.id)

        let model = LibraryModel(session: session)
        model.searchText = "figures"
        await model.reload()
        #expect(model.items.map(\.id) == [item.id], "the recording is not listed")
        #expect(model.pageHits.isEmpty, "a recording has no pages")
        let hit = try #require(model.spokenHits.first)
        #expect(model.spokenHits.count == 1)
        #expect(hit.itemID == item.id && hit.itemName == "Budget memo" && hit.time == 5 && hit.timeText == "0:05")

        model.searchText = "nothing like this"
        await model.reload()
        #expect(model.spokenHits.isEmpty && model.items.isEmpty)
    }
}
