import Foundation
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// Extract Audio and Convert to M4A as the Info sheet runs them: which files
/// are offered what, and the job from the button to the new item in the
/// library, beside the original.
@MainActor @Suite(.serialized) struct AudioExtractionJobTests {
    private func session() async throws -> (URL, LibrarySession, LibraryStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AudioExtractionJob-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        return (root, session, try #require(session.environment?.store))
    }

    private func file(_ data: Data, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AudioSource-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    @Test func eachFileIsOfferedWhatSuitsIt() async throws {
        let movie = try file(try await SyntheticMedia.movieWithSound(seconds: 2), named: "Harbour.mov")
        let silent = try file(try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10), named: "Grey.mov")
        let wave = try file(SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 44_100), named: "Walk.wav")
        let m4a = try file(try await SyntheticDocuments.taggedAudio(seconds: 2), named: "Walk.m4a")
        let pdf = try file(SyntheticDocuments.textPDF(pages: ["A page"]), named: "Page.pdf")
        #expect(await AudioExtractionOffer.for(movie, uti: "com.apple.quicktime-movie") == .extract)
        #expect(await AudioExtractionOffer.for(silent, uti: "com.apple.quicktime-movie") == nil, "a silent video")
        #expect(await AudioExtractionOffer.for(wave, uti: "com.microsoft.waveform-audio") == .convert)
        #expect(await AudioExtractionOffer.for(m4a, uti: "com.apple.m4a-audio") == nil, "already M4A")
        #expect(await AudioExtractionOffer.for(pdf, uti: "com.adobe.pdf") == nil)
    }

    /// The new item lands in the original's folder, named for it, as an M4A
    /// that plays; the original is still there as it was.
    @Test func theSoundLandsBesideTheVideo() async throws {
        let (root, session, store) = try await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try await store.createFolder(named: "Trips")
        let source = try file(try await SyntheticMedia.movieWithSound(seconds: 2), named: "Harbour clip.mov")
        _ = try await FileItemImporter(store: store).importFile(at: source, into: folder.id)
        let summary = try #require(try await store.items(in: .folder(folder.id)).first)

        let job = AudioExtractionJob()
        job.start(.extract, from: source, for: summary, in: session)
        #expect(job.progress != nil)
        #expect(await waitFor(timeout: .seconds(30)) { job.progress == nil }, "it never finished")
        #expect(job.result == L10n.audioSaved("Harbour clip (Audio)"), "\(job.result ?? "nothing said")")

        let items = try await store.items(in: .folder(folder.id))
        #expect(items.count == 2)
        let audio = try #require(items.first(where: { $0.item.name == "Harbour clip (Audio)" }))
        #expect(audio.file?.uti == "com.apple.m4a-audio")
        #expect(items.contains { $0.id == summary.id }, "the video went")
    }

    @Test func convertedAudioIsNamedSo() async throws {
        let (root, session, store) = try await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try file(SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 44_100), named: "Walk.wav")
        _ = try await FileItemImporter(store: store).importFile(at: source)
        let summary = try #require(try await store.items(in: .all).first)
        let job = AudioExtractionJob()
        job.start(.convert, from: source, for: summary, in: session)
        #expect(await waitFor(timeout: .seconds(30)) { job.progress == nil })
        #expect(try await store.items(in: .all).contains { $0.item.name == "Walk (M4A)" })
    }

    /// Cancelled part-way: nothing said, nothing added. Under load the
    /// progress this waits for can reach the main actor after the file is
    /// already written; that Cancel adds nothing either (the two tests below
    /// take each late moment on purpose).
    @Test func cancellingAddsNothing() async throws {
        let (root, session, store) = try await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try file(SyntheticDocuments.wavAudio(seconds: 600, sampleRate: 44_100), named: "Long.wav")
        _ = try await FileItemImporter(store: store).importFile(at: source)
        let summary = try #require(try await store.items(in: .all).first)
        let job = AudioExtractionJob()
        job.start(.convert, from: source, for: summary, in: session)
        #expect(await waitFor(timeout: .seconds(30)) { (job.progress ?? 0) > 0.01 }, "it never started")
        job.cancel()
        #expect(await waitFor(timeout: .seconds(30)) { job.progress == nil })
        #expect(job.result == nil)
        #expect(try await store.items(in: .all).count == 1, "something was added after Cancel")
    }

    /// QA's failure (2026-12-04, under heavy load): Cancel came after the
    /// last sample was written, and the item was added and reported saved.
    /// Now that Cancel adds nothing and says nothing.
    @Test func aCancelAfterTheFileIsWrittenAddsNothing() async throws {
        let (root, session, store) = try await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try file(SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 44_100), named: "Walk.wav")
        _ = try await FileItemImporter(store: store).importFile(at: source)
        let summary = try #require(try await store.items(in: .all).first)
        let job = AudioExtractionJob()
        var seen: [AudioExtractionJob.Step] = []
        job.afterStep = { step in
            seen.append(step)
            if step == .written { job.cancel() }
        }
        job.start(.convert, from: source, for: summary, in: session)
        #expect(await waitFor(timeout: .seconds(30)) { job.progress == nil }, "it never finished")
        // Not imported and then taken out again: never imported at all.
        #expect(seen == [.written], "it went on to import: \(seen)")
        #expect(job.result == nil, "\(job.result ?? "")")
        #expect(try await store.items(in: .all).map(\.item.name) == ["Walk"], "something was added after Cancel")
        #expect(try await store.integrityCheck().isEmpty)
    }

    /// Cancel while the new file was being added (the sheet closing at that
    /// moment cancels too): the item is taken out again, not left for
    /// someone to find, nor in Recently Deleted.
    @Test func aCancelDuringTheImportTakesTheItemOutAgain() async throws {
        let (root, session, store) = try await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try file(SyntheticDocuments.wavAudio(seconds: 2, sampleRate: 44_100), named: "Walk.wav")
        _ = try await FileItemImporter(store: store).importFile(at: source)
        let summary = try #require(try await store.items(in: .all).first)
        let job = AudioExtractionJob()
        var seen: [AudioExtractionJob.Step] = []
        job.afterStep = { step in
            seen.append(step)
            if step == .imported { job.cancel() }
        }
        job.start(.convert, from: source, for: summary, in: session)
        #expect(await waitFor(timeout: .seconds(30)) { job.progress == nil }, "it never finished")
        #expect(seen == [.written, .imported], "the import never happened: \(seen)")
        #expect(job.result == nil, "\(job.result ?? "")")
        #expect(try await store.items(in: .all).map(\.item.name) == ["Walk"], "the item was left after Cancel")
        #expect(try await store.items(in: .recentlyDeleted).isEmpty, "it was left in Recently Deleted")
        #expect(try await store.integrityCheck().isEmpty)
    }
}
