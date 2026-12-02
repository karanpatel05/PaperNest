import Foundation
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// A recording opened from a folder or list plays the others shown with it:
/// in their order, with Previous and Next, on to the next at the end, past
/// one that will not open, and with the place of the one left kept. The
/// recordings are generated and imported the way a real file is. Played muted.
@MainActor @Suite(.serialized) struct FilePreviewModelTests {
    private struct Library {
        let root: URL
        let store: LibraryStore
        /// By name, as imported.
        var items: [String: LibraryStore.ItemSummary] = [:]

        subscript(_ name: String) -> LibraryStore.ItemSummary { items[name]! }
    }

    /// Recordings named by their own title and `seconds` long, and a text
    /// file, which is not a recording.
    private func library(_ recordings: [(String, Double)]) async throws -> Library {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FilePreviewModel-\(UUID())")
        var library = Library(root: root, store: try LibraryStore(directory: root.appendingPathComponent("Library")))
        let outside = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        var files: [(String, Data, String)] = []
        for (title, seconds) in recordings {
            files.append((title, try await SyntheticDocuments.taggedAudio(seconds: seconds, title: title), "\(title).m4a"))
        }
        files.append(("Notes", Data("Not a recording.".utf8), "Notes.txt"))
        for (name, data, filename) in files {
            let source = outside.appendingPathComponent(filename)
            try data.write(to: source)
            let made = try await FileItemImporter(store: library.store).importFile(at: source)
            let summary = try #require(try await library.store.items(in: .all).first { $0.id == made.id })
            library.items[name] = summary
        }
        return library
    }

    private func model(_ tapped: LibraryStore.ItemSummary, in list: [LibraryStore.ItemSummary],
                       library: Library) async -> FilePreviewModel {
        let model = FilePreviewModel(request: FilePreviewRequest(summary: tapped, list: list))
        model.muted = true
        await model.start(in: library.store)
        return model
    }

    @Test func aRecordingPlaysTheOthersShownWithItInTheirOrder() async throws {
        let library = try await library([("Alpha", 4), ("Bravo", 5), ("Charlie", 6)])
        defer { try? FileManager.default.removeItem(at: library.root) }
        let shown = [library["Alpha"], library["Notes"], library["Bravo"], library["Charlie"]]
        let model = await model(library["Bravo"], in: shown, library: library)
        defer { model.close() }

        let queue = try #require(model.queue, "no list")
        #expect(queue.items == [library["Alpha"].id, library["Bravo"].id, library["Charlie"].id], "the text file is in it")
        #expect(queue.number == 2 && queue.count == 3)
        #expect(model.player?.title == "Bravo")

        await model.playNext()
        #expect(model.current.id == library["Charlie"].id)
        #expect(model.player?.title == "Charlie")
        #expect(abs((model.player?.duration ?? 0) - 6) < 0.1)
        #expect(!model.canPlayNext, "Next goes past the end with repeat off")
        await model.playNext()
        #expect(model.current.id == library["Charlie"].id)

        await model.playPrevious()
        #expect(model.current.id == library["Bravo"].id && model.player?.title == "Bravo")
    }

    @Test func oneRecordingAloneOrAFileIsNoList() async throws {
        let library = try await library([("Alpha", 4)])
        defer { try? FileManager.default.removeItem(at: library.root) }
        let shown = [library["Alpha"], library["Notes"]]
        let alone = await model(library["Alpha"], in: shown, library: library)
        #expect(alone.queue == nil)
        #expect(alone.player?.title == "Alpha")
        alone.close()

        let file = await model(library["Notes"], in: shown, library: library)
        #expect(file.queue == nil)
        #expect(file.preparedCopy != nil, "a file that is not a recording no longer opens in Quick Look")
        file.close()
    }

    /// Two presses of Next before the first has opened its recording land two
    /// on, with that one's own title and length. Pressed six times round the
    /// list, since which opening finishes first is up to the system.
    @Test func twoQuickNextsLandTwoOn() async throws {
        let lengths = ["Alpha": 4.0, "Bravo": 5.0, "Charlie": 6.0]
        let library = try await library(lengths.map { ($0.key, $0.value) })
        defer { try? FileManager.default.removeItem(at: library.root) }
        let model = await model(library["Alpha"], in: [library["Alpha"], library["Bravo"], library["Charlie"]],
                                library: library)
        defer { model.close() }
        model.cycleRepeat()
        for round in 1...6 {
            let landing = try #require(model.queue).items[(try #require(model.queue).position + 2) % 3]
            async let first: Void = model.playNext()
            async let second: Void = model.playNext()
            _ = await (first, second)
            #expect(model.current.id == landing, "round \(round)")
            let name = model.current.item.name
            #expect(model.player?.title == name, "round \(round): the player holds another recording")
            #expect(abs((model.player?.duration ?? 0) - (lengths[name] ?? 0)) < 0.1,
                    "round \(round): the player holds another recording's file")
        }
    }

    @Test func theOneLeftKeepsItsPlaceWhenNextIsPressed() async throws {
        let library = try await library([("Long talk", 70), ("Short", 4)])
        defer { try? FileManager.default.removeItem(at: library.root) }
        let model = await model(library["Long talk"], in: [library["Long talk"], library["Short"]], library: library)
        defer { model.close() }
        let player = try #require(model.player)
        await player.seek(to: 30)
        await model.playNext()
        #expect(model.player?.title == "Short")
        await model.player?.finishKeeping()
        #expect(try await library.store.playbackPosition(of: library["Long talk"].id) == 30)

        // And it is picked up there again from the list.
        await model.playPrevious()
        #expect(model.current.id == library["Long talk"].id)
        #expect(model.player?.resumedFrom == 30)
    }

    /// Past three seconds in, Previous starts this one again; before, it
    /// goes to the one before; at the first, it starts it again.
    @Test func previousStartsOverOrGoesBack() async throws {
        let library = try await library([("Alpha", 8), ("Bravo", 8)])
        defer { try? FileManager.default.removeItem(at: library.root) }
        let model = await model(library["Bravo"], in: [library["Alpha"], library["Bravo"]], library: library)
        defer { model.close() }
        await model.player?.seek(to: 5)
        await model.playPrevious()
        #expect(model.current.id == library["Bravo"].id)
        #expect(model.player?.elapsed == 0)
        await model.playPrevious()
        #expect(model.current.id == library["Alpha"].id)
        await model.player?.seek(to: 2)
        await model.playPrevious()
        #expect(model.current.id == library["Alpha"].id && model.player?.elapsed == 0)
    }

    /// Played to its end, the next one plays by itself; repeating one plays
    /// the same one again.
    @Test func theEndOfOneMovesOnByItself() async throws {
        let library = try await library([("Alpha", 1.5), ("Bravo", 4)])
        defer { try? FileManager.default.removeItem(at: library.root) }
        let model = await model(library["Alpha"], in: [library["Alpha"], library["Bravo"]], library: library)
        defer { model.close() }
        await model.player?.play()
        #expect(await waitFor(timeout: .seconds(15)) { model.current.id == library["Bravo"].id },
                "the next did not follow the end of the first")
        #expect(await waitFor(timeout: .seconds(5)) { model.player?.isPlaying == true }, "the next did not play")
        #expect(model.player?.title == "Bravo")

        model.cycleRepeat()
        model.cycleRepeat()
        #expect(model.queue?.repeatMode == .one)
        await model.finished()
        #expect(model.current.id == library["Bravo"].id, "repeating one moved on")
        #expect(model.player?.isPlaying == true)
    }

    /// The end of a recording skips one that will not open; choosing it
    /// shows why, and the list goes on from there.
    @Test func oneThatWillNotOpenIsSkippedAtTheEndAndShownWhenChosen() async throws {
        let library = try await library([("Alpha", 4), ("Gone", 4), ("Charlie", 4)])
        defer { try? FileManager.default.removeItem(at: library.root) }
        let gone = try #require(library["Gone"].file)
        try FileManager.default.removeItem(at: library.store.assets.url(for: gone.assetID, kind: .file))
        let model = await model(library["Alpha"], in: [library["Alpha"], library["Gone"], library["Charlie"]],
                                library: library)
        defer { model.close() }

        await model.finished()
        #expect(model.current.id == library["Charlie"].id, "the end of Alpha stopped at the missing one")
        #expect(model.player?.isPlaying == true)

        await model.playPrevious()
        #expect(model.current.id == library["Gone"].id)
        #expect(model.isFailed, "the missing one was not said to be missing")
        #expect(model.queue != nil)
        await model.playNext()
        #expect(model.current.id == library["Charlie"].id && model.player?.title == "Charlie")
    }

    @Test func shuffleKeepsTheOnePlaying() async throws {
        let library = try await library([("Alpha", 4), ("Bravo", 4), ("Charlie", 4)])
        defer { try? FileManager.default.removeItem(at: library.root) }
        let model = await model(library["Bravo"], in: [library["Alpha"], library["Bravo"], library["Charlie"]],
                                library: library)
        defer { model.close() }
        model.toggleShuffle()
        #expect(model.queue?.isShuffled == true && model.queue?.number == 1)
        #expect(model.current.id == library["Bravo"].id && model.player?.title == "Bravo")
        model.toggleShuffle()
        #expect(model.queue?.isShuffled == false && model.queue?.number == 2)
    }
}
