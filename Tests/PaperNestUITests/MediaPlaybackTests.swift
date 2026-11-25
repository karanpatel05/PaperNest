import AVFoundation
import Foundation
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// The player behind an audio or video file item: what it streams, what it
/// copies, what it hands back to Quick Look, and how it moves. The media is
/// generated (silent audio, flat grey frames) and imported the way a real
/// file is, so each item records the type an import records. Played muted.
@MainActor @Suite(.serialized) struct MediaPlaybackTests {
    private func library() throws -> (URL, LibraryStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MediaPlayback-\(UUID())")
        return (root, try LibraryStore(directory: root))
    }

    /// Imports `data` as a file named `filename`, as the Files picker does.
    private func importFile(_ data: Data, named filename: String, into store: LibraryStore, at root: URL) async throws -> FilePayload {
        let outside = root.deletingLastPathComponent().appendingPathComponent("MediaSource-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        let source = outside.appendingPathComponent(filename)
        try data.write(to: source)
        let item = try await FileItemImporter(store: store).importFile(at: source)
        return try #require(try await store.filePayload(item.id))
    }

    /// Opened as the preview opens it: for the item holding `payload`.
    private func opened(_ payload: FilePayload, in store: LibraryStore) async -> (MediaPlayback, MediaPlayback.Opening) {
        let playback = MediaPlayback()
        playback.player.isMuted = true
        let item = (try? await store.items(in: .all).first(where: { $0.file == payload })?.item.id) ?? ItemID.make()
        return (playback, await playback.open(payload, item: item, in: store))
    }

    private func itemID(of payload: FilePayload, in store: LibraryStore) async throws -> ItemID {
        try #require(try await store.items(in: .all).first(where: { $0.file == payload })?.item.id)
    }

    private func isReady(_ opening: MediaPlayback.Opening) -> Bool {
        if case .ready = opening { true } else { false }
    }

    @Test func anM4AStreamsFromTheStoredFileWithItsOwnTags() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 20, title: "Morning Walk", artist: "Ana Ruiz")
        let payload = try await importFile(audio, named: "walk.m4a", into: store, at: root)
        #expect(payload.uti == "com.apple.m4a-audio")
        let (playback, opening) = await opened(payload, in: store)
        defer { playback.stop() }
        #expect(isReady(opening))
        #expect(playback.source == .stored, "a copy was made of a file that streams")
        #expect(abs(playback.duration - 20) < 0.1)
        #expect(!playback.hasVideo)
        #expect(playback.title == "Morning Walk" && playback.artist == "Ana Ruiz")
    }

    /// WAVE streams too, its title and artist read from its own INFO chunk.
    @Test func aWAVStreamsWithItsOwnTags() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = SyntheticDocuments.wavAudio(seconds: 4, title: "Morning Walk", artist: "Ana Ruiz")
        let payload = try await importFile(audio, named: "walk.wav", into: store, at: root)
        let (playback, opening) = await opened(payload, in: store)
        defer { playback.stop() }
        #expect(isReady(opening) && playback.source == .stored)
        #expect(abs(playback.duration - 4) < 0.1)
        #expect(playback.title == "Morning Walk" && playback.artist == "Ana Ruiz")
    }

    @Test func aMovieHasAPicture() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let clip = try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10)
        let payload = try await importFile(clip, named: "harbour.mov", into: store, at: root)
        let (playback, opening) = await opened(payload, in: store)
        defer { playback.stop() }
        #expect(isReady(opening) && playback.source == .stored)
        #expect(playback.hasVideo)
        #expect(abs(playback.duration - 2) < 0.1)
    }

    /// `.m4b` has no MIME type to tell AVFoundation what the stored file is,
    /// so it plays from a copy that carries the extension.
    @Test func anAudiobookPlaysFromACopy() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 3, title: "Chapter One")
        let payload = try await importFile(audio, named: "Chapter One.m4b", into: store, at: root)
        let (playback, opening) = await opened(payload, in: store)
        defer { playback.stop() }
        #expect(isReady(opening))
        #expect(playback.source == .copy)
        #expect(abs(playback.duration - 3) < 0.1)
    }

    /// Bytes that only claim to be audio: handed back for Quick Look, with
    /// the copy it needs, rather than a player that cannot play.
    @Test func bytesThatAreNotAudioGoToQuickLook() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try await importFile(Data("not audio at all".utf8), named: "broken.m4a", into: store, at: root)
        #expect(FileKind.isPlayableMedia(payload.uti))
        let (playback, opening) = await opened(payload, in: store)
        defer { playback.stop() }
        guard case .notPlayable(let copy) = opening else {
            Issue.record("expected not playable, got \(opening)")
            return
        }
        #expect(copy.map { FileManager.default.fileExists(atPath: $0.url.path) } == true)
        #expect(playback.player.currentItem == nil)
    }

    /// The stored file gone: the same answer the preview gives today.
    @Test func aFileThatIsNotThereIsMissing() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 2)
        let payload = try await importFile(audio, named: "gone.m4a", into: store, at: root)
        let record = try #require(try await store.assetRecord(payload.assetID))
        try FileManager.default.removeItem(at: store.assets.url(for: payload.assetID, kind: record.kind))
        let (playback, opening) = await opened(payload, in: store)
        guard case .missing = opening else {
            Issue.record("expected missing, got \(opening)")
            return
        }
        #expect(playback.player.currentItem == nil)
    }

    /// Fifteen seconds exactly, and never past either end.
    @Test func skipsAreExactAndStayInsideTheFile() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 20)
        let (playback, _) = await opened(try await importFile(audio, named: "skip.m4a", into: store, at: root), in: store)
        defer { playback.stop() }
        await playback.skip(by: 15)
        #expect(playback.elapsed == 15)
        #expect(abs(playback.player.currentTime().seconds - 15) < 0.01)
        await playback.skip(by: 15)
        #expect(playback.elapsed == playback.duration && playback.isAtEnd)
        await playback.skip(by: -15)
        #expect(abs(playback.elapsed - (playback.duration - 15)) < 0.01)
        await playback.skip(by: -15)
        #expect(playback.elapsed == 0)
        await playback.seek(to: 12.5)
        #expect(abs(playback.player.currentTime().seconds - 12.5) < 0.01)
    }

    @Test func theSpeedStepsRoundAndAppliesWhilePlaying() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 20)
        let (playback, _) = await opened(try await importFile(audio, named: "speed.m4a", into: store, at: root), in: store)
        defer { playback.stop() }
        var seen: [Float] = []
        for _ in MediaPlayback.rates {
            playback.nextRate()
            seen.append(playback.rate)
        }
        #expect(seen == [1.25, 1.5, 2, 0.75, 1])
        playback.nextRate()
        await playback.play()
        #expect(await waitFor { playback.player.rate == 1.25 }, "playing at \(playback.player.rate)")
        playback.nextRate()
        #expect(playback.player.rate == 1.5)
    }

    /// Played to the end it stops there; Play then starts it again.
    @Test func itPlaysToTheEndAndStartsAgain() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let clip = try await SyntheticDocuments.videoClip(frames: 10, framesPerSecond: 10)
        let (playback, _) = await opened(try await importFile(clip, named: "short.mov", into: store, at: root), in: store)
        defer { playback.stop() }
        await playback.play()
        #expect(await waitFor(timeout: .seconds(10)) { playback.isPlaying && playback.elapsed > 0 }, "never started")
        #expect(await waitFor(timeout: .seconds(10)) { !playback.isPlaying && playback.isAtEnd }, "never reached the end")
        await playback.togglePlay()
        #expect(playback.isPlaying)
        #expect(playback.elapsed < 0.5, "started again at \(playback.elapsed), not the start")
    }

    /// Done takes it all down: nothing playing, nothing held.
    @Test func stoppingLetsGoOfTheFile() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 20)
        let (playback, _) = await opened(try await importFile(audio, named: "stop.m4a", into: store, at: root), in: store)
        await playback.play()
        #expect(await waitFor { playback.player.timeControlStatus == .playing })
        playback.stop()
        #expect(!playback.isPlaying)
        #expect(playback.player.currentItem == nil && playback.player.rate == 0)
    }

    /// Left at 0:40 of a ninety-second file: opened again there, saying so.
    /// Start Over goes back and forgets it.
    @Test func aLongFileOpensWhereItWasLeft() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 90)
        let payload = try await importFile(audio, named: "talk.m4a", into: store, at: root)
        let item = try await itemID(of: payload, in: store)

        let first = await opened(payload, in: store).0
        #expect(first.resumedFrom == nil && first.elapsed == 0)
        await first.seek(to: 40)
        first.pause()
        await first.finishKeeping()
        first.stop()
        #expect(try await store.playbackPosition(of: item) == 40)

        let again = await opened(payload, in: store).0
        defer { again.stop() }
        #expect(again.elapsed == 40 && again.resumedFrom == 40)
        #expect(abs(again.player.currentTime().seconds - 40) < 0.01)
        await again.startOver()
        await again.finishKeeping()
        #expect(again.elapsed == 0 && again.resumedFrom == nil)
        #expect(try await store.playbackPosition(of: item) == nil, "Start Over did not forget it")
    }

    /// Moving it is the person's choice: "picked up at" goes.
    @Test func movingItClearsPickedUpAt() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try await importFile(try await SyntheticDocuments.taggedAudio(seconds: 90), named: "move.m4a",
                                           into: store, at: root)
        try await store.setPlaybackPosition(30, of: try await itemID(of: payload, in: store))
        let playback = await opened(payload, in: store).0
        defer { playback.stop() }
        #expect(playback.resumedFrom == 30)
        await playback.skip(by: 15)
        #expect(playback.resumedFrom == nil && playback.elapsed == 45)
    }

    /// The first and last seconds, and a short clip, are never kept.
    @Test func theEdgesAndShortFilesStartAtTheBeginning() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let long = try await importFile(try await SyntheticDocuments.taggedAudio(seconds: 90), named: "long.m4a",
                                        into: store, at: root)
        let longID = try await itemID(of: long, in: store)
        let playback = await opened(long, in: store).0
        await playback.seek(to: 40)
        playback.pause()
        await playback.seek(to: 87)
        playback.pause()
        await playback.finishKeeping()
        playback.stop()
        #expect(try await store.playbackPosition(of: longID) == nil, "left near the end, it was kept")
        try await store.setPlaybackPosition(3, of: longID)
        let nearStart = await opened(long, in: store).0
        #expect(nearStart.elapsed == 0 && nearStart.resumedFrom == nil, "kept near the start, it was picked up")
        nearStart.stop()

        let short = try await importFile(try await SyntheticDocuments.taggedAudio(seconds: 20), named: "short.m4a",
                                         into: store, at: root)
        let shortID = try await itemID(of: short, in: store)
        let clip = await opened(short, in: store).0
        await clip.seek(to: 12)
        clip.pause()
        await clip.finishKeeping()
        clip.stop()
        #expect(try await store.playbackPosition(of: shortID) == nil, "a short clip's place was kept")
    }

    /// While it plays, where it is gets written down without a pause.
    @Test func playingWritesThePlaceDown() async throws {
        let (root, store) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = try await importFile(try await SyntheticDocuments.taggedAudio(seconds: 90), named: "play.m4a",
                                           into: store, at: root)
        let item = try await itemID(of: payload, in: store)
        let playback = await opened(payload, in: store).0
        defer { playback.stop() }
        await playback.seek(to: 30)
        playback.nextRate()
        playback.nextRate()
        playback.nextRate()
        await playback.play()
        #expect(await waitFor(timeout: .seconds(15)) { playback.elapsed > 30 + MediaPlayback.rememberEvery + 1 })
        await playback.finishKeeping()
        let kept = try #require(try await store.playbackPosition(of: item))
        #expect(kept > 30 + MediaPlayback.rememberEvery - 1, "kept \(kept)")
    }

    @Test func whatCountsAsMedia() {
        for uti in ["com.apple.m4a-audio", "public.mp3", "com.apple.quicktime-movie", "public.mpeg-4",
                    "com.apple.protected-mpeg-4-audio-b", "com.microsoft.waveform-audio"] {
            #expect(FileKind.isPlayableMedia(uti), "\(uti)")
        }
        for uti in ["com.adobe.pdf", "public.png", "public.zip-archive", "public.data", "not a type"] {
            #expect(!FileKind.isPlayableMedia(uti), "\(uti)")
        }
    }

    @Test func timesReadAsAPlayerShowsThem() {
        let english = Locale(identifier: "en_US")
        #expect(MediaTime.text(0, showingHours: false, locale: english) == "0:00")
        #expect(MediaTime.text(75.9, showingHours: false, locale: english) == "1:15")
        #expect(MediaTime.text(3725, showingHours: true, locale: english) == "1:02:05")
        #expect(MediaTime.text(-3, showingHours: false, locale: english) == "0:00")
    }
}
