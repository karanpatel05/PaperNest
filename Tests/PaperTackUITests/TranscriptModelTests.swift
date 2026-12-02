import Foundation
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// The Transcript sheet's model on this Mac: a recording's transcript made on
/// the device (real recognition of generated speech), kept, corrected line
/// by line, and deleted.
@MainActor @Suite(.serialized) struct TranscriptModelTests {
    private func library() async throws -> (URL, LibraryStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TranscriptModel-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        return (root, try #require(session.environment?.store))
    }

    private func item(_ data: Data, named name: String, in store: LibraryStore) async throws -> LibraryStore.ItemSummary {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TranscriptSource-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent(name)
        try data.write(to: source)
        let made = try await FileItemImporter(store: store).importFile(at: source)
        return try #require(try await store.items(in: .all).first { $0.id == made.id })
    }

    @Test(.enabled(if: Transcription.systemSupportsTranscription))
    func aRecordingIsTranscribedAndKept() async throws {
        let (root, store) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let spoken = try await SyntheticMedia.spokenAudio("The quarterly report is ready. Please review the budget before Friday.")
        let summary = try await item(spoken, named: "Memo.caf", in: store)
        let model = TranscriptModel()
        await model.load(summary.id, from: store)
        #expect(model.loaded && model.transcript == nil)

        model.transcribe(summary, language: "en_US", store: store)
        #expect(model.phase != nil)
        #expect(await waitFor(timeout: .seconds(60)) { model.phase == nil }, "it never finished")
        #expect(model.message == nil, "\(model.message ?? "")")
        let made = try #require(model.transcript)
        #expect(made.locale == "en_US" && !made.edited)
        let words = made.lines.map(\.text).joined(separator: " ").lowercased()
        #expect(words.contains("quarterly") && words.contains("budget"), "\(words)")
        #expect(model.drafts == made.lines.map(\.text))
        #expect(try await store.transcript(of: summary.id) == made, "not kept in the library")
    }

    @Test(.enabled(if: Transcription.systemSupportsTranscription))
    func silenceSaysSoAndKeepsNothing() async throws {
        let (root, store) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let summary = try await item(SyntheticDocuments.wavAudio(seconds: 3, sampleRate: 16_000), named: "Quiet.wav", in: store)
        let model = TranscriptModel()
        await model.load(summary.id, from: store)
        model.transcribe(summary, language: "en_US", store: store)
        #expect(await waitFor(timeout: .seconds(60)) { model.phase == nil })
        #expect(model.message == L10n.transcriptNoSpeech)
        #expect(model.transcript == nil)
        #expect(try await store.transcript(of: summary.id) == nil)
    }

    /// A corrected line is kept once the library has it; a line left as it
    /// was is not written again.
    @Test func linesAreCorrectedAndKept() async throws {
        let (root, store) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let summary = try await item(SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 16_000), named: "Memo.wav", in: store)
        let stored = Transcript(locale: "en_US", lines: [
            TranscriptLine(start: 0, end: 1, text: "First line."), TranscriptLine(start: 1, end: 2, text: "Second line."),
        ])
        try await store.saveTranscript(stored, for: summary.id)
        let model = TranscriptModel()
        await model.load(summary.id, from: store)
        #expect(model.transcript == stored && model.drafts == ["First line.", "Second line."])

        await model.keepAll(of: summary.id, in: store)
        #expect(try await store.transcript(of: summary.id)?.edited == false, "an unchanged line was written")
        model.drafts[1] = "  Second line, corrected. "
        await model.keepLine(1, of: summary.id, in: store)
        let kept = try #require(try await store.transcript(of: summary.id))
        #expect(kept.lines.map(\.text) == ["First line.", "Second line, corrected."])
        #expect(kept.edited && model.transcript == kept)
    }

    @Test func deletingLeavesTheRecording() async throws {
        let (root, store) = try await library()
        defer { try? FileManager.default.removeItem(at: root) }
        let summary = try await item(SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 16_000), named: "Memo.wav", in: store)
        try await store.saveTranscript(Transcript(locale: "en_US", lines: [TranscriptLine(start: 0, end: 1, text: "Hi.")]),
                                       for: summary.id)
        let model = TranscriptModel()
        await model.load(summary.id, from: store)
        await model.delete(of: summary.id, in: store)
        #expect(model.transcript == nil && model.drafts.isEmpty)
        #expect(try await store.transcript(of: summary.id) == nil)
        #expect(try await store.items(in: .all).contains { $0.id == summary.id }, "the recording went")
    }

    @Test func theLanguagesOfferedAreDistinct() {
        let languages = TranscriptPanel.languages
        #expect(Set(["en_US", "fr_FR", "es_ES"]).isSubset(of: Set(languages)) || languages.count >= 3)
        let codes = languages.map { Locale(identifier: $0).language.languageCode?.identifier ?? $0 }
        #expect(Set(codes).count == codes.count, "\(languages)")
    }
}
