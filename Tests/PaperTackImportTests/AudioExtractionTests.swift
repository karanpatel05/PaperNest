import Foundation
import Testing
import PaperTackTestSupport
import PaperTackImport

/// The sound of a video, or an audio file, written again as AAC in an M4A:
/// read back with `MediaInspection`, never by trusting the writer.
@Suite struct AudioExtractionTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioExtractionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Records every progress value it hears.
    final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var _values: [Double] = []
        func add(_ value: Double) { lock.withLock { _values.append(value) } }
        var values: [Double] { lock.withLock { _values } }
    }

    @Test func aVideosSoundBecomesAnM4AAndTheVideoIsLeftAsItWas() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = directory.appendingPathComponent("Harbour.mov")
        let bytes = try await SyntheticMedia.movieWithSound(seconds: 3)
        try bytes.write(to: movie)
        let before = try #require(try await MediaInspection.inspect(at: movie))
        #expect(before.hasAudio && before.hasVideo, "the fixture is not a video with sound")

        let output = directory.appendingPathComponent("Harbour (Audio).m4a")
        let heard = Heard()
        try await AudioExtraction.writeM4A(from: movie, to: output) { heard.add($0) }
        let info = try #require(try await MediaInspection.inspect(at: output))
        #expect(info.hasAudio && !info.hasVideo)
        #expect(abs((info.duration ?? 0) - 3) < 0.2, "\(info.duration ?? -1) s")
        #expect(try Data(contentsOf: movie) == bytes, "the video was changed")
        #expect(heard.values.last == 1)
        #expect(heard.values == heard.values.sorted(), "progress went backwards")
    }

    /// An audio file in another form keeps its own title and artist.
    @Test func aWAVBecomesAnM4AWithItsTags() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wave = directory.appendingPathComponent("Walk.wav")
        try SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 44_100, title: "Morning Walk", artist: "Ana Ruiz")
            .write(to: wave)
        let output = directory.appendingPathComponent("Walk (M4A).m4a")
        try await AudioExtraction.writeM4A(from: wave, to: output)
        let info = try #require(try await MediaInspection.inspect(at: output))
        #expect(abs((info.duration ?? 0) - 2) < 0.2)
        #expect(info.title == "Morning Walk" && info.artist == "Ana Ruiz")
    }

    /// Low sample rates, as voice memos and the system's speech have: a
    /// fixed 96 kbps was refused on iOS for 22.05 kHz mono.
    @Test func lowSampleRatesAreWritten() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for rate in [8_000, 16_000, 22_050] {
            let wave = directory.appendingPathComponent("memo-\(rate).wav")
            try SyntheticDocuments.wavAudio(seconds: 2, sampleRate: rate).write(to: wave)
            let output = directory.appendingPathComponent("memo-\(rate).m4a")
            try await AudioExtraction.writeM4A(from: wave, to: output)
            let info = try #require(try await MediaInspection.inspect(at: output))
            #expect(abs((info.duration ?? 0) - 2) < 0.2, "\(rate) Hz: \(info.duration ?? -1) s")
        }
    }

    /// No sound: said so, and nothing is written.
    @Test func aSilentVideoHasNoSoundToTake() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = directory.appendingPathComponent("Grey.mov")
        try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10).write(to: movie)
        #expect(await AudioExtraction.hasAudio(movie) == false)
        let output = directory.appendingPathComponent("Grey (Audio).m4a")
        await #expect(throws: AudioExtraction.Failure.noAudio) {
            try await AudioExtraction.writeM4A(from: movie, to: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func bytesThatAreNotMediaAreUnreadable() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = directory.appendingPathComponent("broken.mov")
        try Data("not a movie".utf8).write(to: fake)
        #expect(await AudioExtraction.hasAudio(fake) == false)
        let output = directory.appendingPathComponent("broken.m4a")
        await #expect(throws: AudioExtraction.Failure.self) {
            try await AudioExtraction.writeM4A(from: fake, to: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    /// Cancelled part-way: it stops, and what it had written is gone.
    @Test func cancellingStopsAndLeavesNothing() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wave = directory.appendingPathComponent("Long.wav")
        try SyntheticDocuments.wavAudio(seconds: 600, sampleRate: 44_100).write(to: wave)
        let output = directory.appendingPathComponent("Long (M4A).m4a")
        let heard = Heard()
        let work = Task { try await AudioExtraction.writeM4A(from: wave, to: output) { heard.add($0) } }
        for _ in 0..<500 where (heard.values.last ?? 0) < 0.01 { try await Task.sleep(for: .milliseconds(10)) }
        #expect((heard.values.last ?? 0) > 0, "it never started")
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect((heard.values.last ?? 1) < 1, "it finished before it was cancelled")
        #expect(!FileManager.default.fileExists(atPath: output.path), "a part-written file was left")
    }
}
