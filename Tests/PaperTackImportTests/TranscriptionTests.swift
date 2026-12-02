import Foundation
import Testing
import PaperTackCore
import PaperTackTestSupport
import PaperTackImport

/// Recognising speech on the device, for real: generated speech (the system
/// voice) transcribed by `SpeechAnalyzer` on this Mac. Stable words are
/// compared, never the exact text. English only: its model is installed on
/// the machine these ran on; another language would download one.
/// Serialized: the analyzer and the synthesiser are heavy to run side by side.
@Suite(.serialized) struct TranscriptionTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscriptionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    final class Phases: @unchecked Sendable {
        private let lock = NSLock()
        private var _seen: [Transcription.Phase] = []
        func add(_ phase: Transcription.Phase) { lock.withLock { _seen.append(phase) } }
        var seen: [Transcription.Phase] { lock.withLock { _seen } }
    }

    /// The path the app takes: the speech made an M4A first (as Extract Audio
    /// writes it), then recognised.
    @Test(.enabled(if: Transcription.systemSupportsTranscription))
    func spokenWordsAreRecognisedWithTheirTimes() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let spoken = directory.appendingPathComponent("memo.caf")
        try await SyntheticMedia.spokenAudio("The quarterly report is ready. Please review the budget before Friday.")
            .write(to: spoken)
        let m4a = directory.appendingPathComponent("memo.m4a")
        try await AudioExtraction.writeM4A(from: spoken, to: m4a)

        let phases = Phases()
        let pieces = try await Transcription.transcribe(m4a, language: Locale(identifier: "en-US")) { phases.add($0) }
        let lines = TranscriptLines.lines(from: pieces)
        let words = lines.map(\.text).joined(separator: " ").lowercased()
        for word in ["quarterly", "report", "budget", "friday"] {
            #expect(words.contains(word), "\(word) is missing from: \(words)")
        }
        #expect(lines.count >= 2, "two sentences, \(lines.count) lines")
        #expect(zip(lines, lines.dropFirst()).allSatisfy { $0.start <= $1.start }, "times go backwards")
        #expect((lines.last?.end ?? 0) > 2, "the times are not the recording's")
        #expect(phases.seen.last == .transcribing(1))
    }

    /// Silence is no speech, not a failure.
    @Test(.enabled(if: Transcription.systemSupportsTranscription))
    func silenceHasNoWords() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let quiet = directory.appendingPathComponent("quiet.wav")
        try SyntheticDocuments.wavAudio(seconds: 3, sampleRate: 16_000).write(to: quiet)
        let pieces = try await Transcription.transcribe(quiet, language: Locale(identifier: "en-US"))
        #expect(TranscriptLines.lines(from: pieces).isEmpty, "\(pieces)")
    }

    @Test(.enabled(if: Transcription.systemSupportsTranscription))
    func bytesThatAreNotAudioAreUnreadable() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = directory.appendingPathComponent("fake.m4a")
        try Data("not audio".utf8).write(to: fake)
        await #expect(throws: Transcription.Failure.unreadable) {
            try await Transcription.transcribe(fake, language: Locale(identifier: "en-US"))
        }
    }

    /// A language no recogniser has.
    @Test(.enabled(if: Transcription.systemSupportsTranscription))
    func aLanguageWithoutRecognitionIsSaidSo() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let quiet = directory.appendingPathComponent("quiet.wav")
        try SyntheticDocuments.wavAudio(seconds: 1, sampleRate: 16_000).write(to: quiet)
        await #expect(throws: Transcription.Failure.unsupportedLanguage) {
            try await Transcription.transcribe(quiet, language: Locale(identifier: "tlh"))
        }
    }

    @Test(.enabled(if: Transcription.systemSupportsTranscription))
    func cancellingStops() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let long = directory.appendingPathComponent("long.wav")
        try SyntheticDocuments.wavAudio(seconds: 900, sampleRate: 16_000).write(to: long)
        let phases = Phases()
        let work = Task { try await Transcription.transcribe(long, language: Locale(identifier: "en-US")) { phases.add($0) } }
        for _ in 0..<1_000 where !phases.seen.contains(.transcribing(0)) { try await Task.sleep(for: .milliseconds(10)) }
        work.cancel()
        await #expect(throws: CancellationError.self) { _ = try await work.value }
        #expect(phases.seen.last != .transcribing(1), "it finished before it was cancelled")
    }
}
