import Foundation
import MediaPlayer
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// The file in the player as the lock screen, Control Center and the Mac's
/// Now Playing show it, and what their buttons do. The buttons are driven
/// through `NowPlaying.perform`, which is what each system command calls;
/// the system's own press cannot be made from a test. Played muted.
@MainActor @Suite(.serialized) struct NowPlayingTests {
    private var info: [String: Any] { MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:] }

    /// A number Now Playing holds. Read through `NSNumber`: after the round
    /// trip a 0 does not come back as something `as? Double` takes.
    private func number(_ key: String) -> Double? { (info[key] as? NSNumber)?.doubleValue }

    private func opened(_ data: Data, named filename: String) async throws -> (URL, MediaPlayback) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NowPlaying-\(UUID())")
        let store = try LibraryStore(directory: root)
        let source = root.deletingLastPathComponent().appendingPathComponent("NowPlayingSource-\(UUID())-\(filename)")
        try data.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let item = try await FileItemImporter(store: store).importFile(at: source)
        let payload = try #require(try await store.filePayload(item.id))
        let playback = MediaPlayback()
        playback.player.isMuted = true
        guard case .ready = await playback.open(payload, item: item.id, in: store) else {
            Issue.record("the file did not open")
            return (root, playback)
        }
        return (root, playback)
    }

    @Test func itShowsTheFileOnceItPlaysAndGoesWithDone() async throws {
        let cover = SyntheticDocuments.image(width: 80, height: 80, type: .png)
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 90, title: "Long talk", artist: "Ana Ruiz",
                                                             artwork: cover)
        let (root, playback) = try await opened(audio, named: "talk.m4a")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!playback.nowPlaying.isActive, "the system's controls were taken before anything played")

        await playback.play()
        #expect(playback.nowPlaying.isActive)
        #expect(info[MPMediaItemPropertyTitle] as? String == "Long talk")
        #expect(info[MPMediaItemPropertyArtist] as? String == "Ana Ruiz")
        #expect(abs((number(MPMediaItemPropertyPlaybackDuration) ?? 0) - 90) < 0.1)
        #expect(number(MPNowPlayingInfoPropertyPlaybackRate) == 1)
        #expect(info[MPMediaItemPropertyArtwork] is MPMediaItemArtwork, "no cover")

        playback.stop()
        #expect(!playback.nowPlaying.isActive)
        #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil, "Now Playing still shows it after Done")
        #expect(await playback.nowPlaying.perform(.play) == .noActionableNowPlayingItem)
    }

    /// Pause, ±15 s, scrubbing and play/pause from the lock screen move the
    /// player, and what it shows follows.
    @Test func theSystemsButtonsMoveThePlayer() async throws {
        let audio = try await SyntheticDocuments.taggedAudio(seconds: 90, title: "Long talk")
        let (root, playback) = try await opened(audio, named: "talk.m4a")
        defer { try? FileManager.default.removeItem(at: root); playback.stop() }
        await playback.play()
        let now = playback.nowPlaying

        #expect(await now.perform(.pause) == .success)
        #expect(!playback.isPlaying)
        #expect(number(MPNowPlayingInfoPropertyPlaybackRate) == 0, "paused, but shown as playing")

        await now.perform(.seek(30))
        #expect(playback.elapsed == 30)
        #expect(number(MPNowPlayingInfoPropertyElapsedPlaybackTime) == 30)
        await now.perform(.skip(15))
        #expect(playback.elapsed == 45)
        await now.perform(.skip(-15))
        #expect(playback.elapsed == 30)
        #expect(number(MPNowPlayingInfoPropertyElapsedPlaybackTime) == 30)

        await now.perform(.toggle)
        #expect(playback.isPlaying)
        #expect(number(MPNowPlayingInfoPropertyPlaybackRate) == 1)
        playback.nextRate()
        #expect(number(MPNowPlayingInfoPropertyPlaybackRate) == 1.25, "the speed is not shown")
        await now.perform(.toggle)
        #expect(!playback.isPlaying)
    }

    /// A file with no title of its own is shown by its name.
    @Test func anUntitledFileIsShownByItsName() async throws {
        let clip = try await SyntheticDocuments.videoClip(frames: 20, framesPerSecond: 10)
        let (root, playback) = try await opened(clip, named: "Harbour clip.mov")
        defer { try? FileManager.default.removeItem(at: root); playback.stop() }
        await playback.play()
        #expect(playback.displayTitle.hasSuffix("Harbour clip"), "\(playback.displayTitle)")
        #expect(info[MPMediaItemPropertyTitle] as? String == playback.displayTitle)
        #expect(number(MPNowPlayingInfoPropertyMediaType) == Double(MPNowPlayingInfoMediaType.video.rawValue))
    }

    /// Playing from a list, the system's next and previous move through it,
    /// in place of the 15-second skips; alone, it is the skips again. Each
    /// look follows its press with no wait between, so no other player's
    /// update can come in between.
    @Test func theSystemsNextAndPreviousMoveThroughAList() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NowPlayingList-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(directory: root.appendingPathComponent("Library"))
        var summaries: [LibraryStore.ItemSummary] = []
        for title in ["First talk", "Second talk"] {
            let source = root.appendingPathComponent("\(title).m4a")
            try await SyntheticDocuments.taggedAudio(seconds: 20, title: title).write(to: source)
            let made = try await FileItemImporter(store: store).importFile(at: source)
            summaries.append(try #require(try await store.items(in: .all).first { $0.id == made.id }))
        }
        let model = FilePreviewModel(request: FilePreviewRequest(summary: summaries[0], list: summaries))
        model.muted = true
        await model.start(in: store)
        defer { model.close() }
        let commands = MPRemoteCommandCenter.shared()
        await model.player?.play()
        let now = try #require(model.player?.nowPlaying)
        #expect(commands.nextTrackCommand.isEnabled && commands.previousTrackCommand.isEnabled)
        #expect(!commands.skipForwardCommand.isEnabled && !commands.skipBackwardCommand.isEnabled,
                "the skips would take the place of next and previous")

        #expect(await now.perform(.next) == .success)
        #expect(model.current.id == summaries[1].id)
        #expect(info[MPMediaItemPropertyTitle] as? String == "Second talk")
        #expect(!commands.nextTrackCommand.isEnabled, "next is offered at the end of the list")
        #expect(await now.perform(.next) == .noSuchContent)

        #expect(await now.perform(.previous) == .success)
        #expect(model.current.id == summaries[0].id)
        #expect(info[MPMediaItemPropertyTitle] as? String == "First talk")
        #expect(model.player?.isPlaying == true, "moving through the list stopped the sound")

        model.close()
        #expect(commands.skipForwardCommand.isEnabled && commands.nextTrackCommand.isEnabled,
                "the commands were left as the list set them")

        let audio = try await SyntheticDocuments.taggedAudio(seconds: 20, title: "Alone")
        let (aloneRoot, alone) = try await opened(audio, named: "alone.m4a")
        defer { try? FileManager.default.removeItem(at: aloneRoot); alone.stop() }
        await alone.play()
        #expect(commands.skipForwardCommand.isEnabled && !commands.nextTrackCommand.isEnabled)
        #expect(await alone.nowPlaying.perform(.next) == .noSuchContent)
    }
}
