import Foundation
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// The floating video's holder: kept while it floats, shown again and the
/// system answered once, stopped when its window is closed, when the player
/// does not come back in time, or when another takes its place, and shown in
/// one window only. Picture in picture itself is tested on the iPad
/// Simulator (`PictureInPictureUITests`) and, as far as it can be without
/// putting a window on screen, on the Mac (`PictureInPictureMacTests`); this
/// is what happens around it.
@MainActor @Suite(.serialized) struct FloatingVideoTests {
    /// A started preview of a short recording, played muted.
    private func preview() async throws -> (URL, FilePreviewModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FloatingVideo-\(UUID())")
        let store = try LibraryStore(directory: root.appendingPathComponent("Library"))
        let source = root.appendingPathComponent("Clip.m4a")
        try await SyntheticDocuments.taggedAudio(seconds: 4, title: "Clip").write(to: source)
        let made = try await FileItemImporter(store: store).importFile(at: source)
        let summary = try #require(try await store.items(in: .all).first { $0.id == made.id })
        let model = FilePreviewModel(request: FilePreviewRequest(summary: summary))
        model.muted = true
        await model.start(in: store)
        return (root, model)
    }

    /// Records the answers the system is given.
    private final class Answers {
        var given: [Bool] = []
    }

    @Test func aFloatingVideoIsKeptPlayingAndShownAgain() async throws {
        let (root, model) = try await preview()
        defer { try? FileManager.default.removeItem(at: root); model.close() }
        let floating = FloatingVideo()
        floating.float(model)
        #expect(floating.holds(model) && !model.closed)

        let answers = Answers()
        floating.restore(model) { answers.given.append($0) }
        #expect(floating.restoring?.model === model, "the root was not asked to show the player")
        #expect(answers.given.isEmpty, "answered before the player was on screen")
        floating.shown(model)
        #expect(answers.given == [true])
        #expect(!floating.holds(model) && !model.closed)
        // Picture in picture then stops, asked back: nothing more happens.
        floating.stopped(model, restored: true)
        floating.shown(model)
        #expect(answers.given == [true], "the system was answered twice")
        #expect(!model.closed)
    }

    /// The video view moves between windows as the player steps aside; that
    /// is not the player coming back (found on the iPad, 2026-11-25: taken
    /// for it, the preview was closed as it stepped aside).
    @Test func theVideoViewMovingIsNotThePlayerComingBack() async throws {
        let (root, model) = try await preview()
        defer { try? FileManager.default.removeItem(at: root); model.close() }
        let floating = FloatingVideo()
        floating.float(model)
        floating.shown(model)
        #expect(floating.holds(model), "let go of while still floating")
    }

    @Test func closingItsWindowStopsIt() async throws {
        let (root, model) = try await preview()
        defer { try? FileManager.default.removeItem(at: root) }
        let floating = FloatingVideo()
        floating.float(model)
        floating.stopped(model, restored: false)
        #expect(model.closed, "it played on with no player and no window")
        #expect(!floating.holds(model))
    }

    /// Another sheet in the way: the player never comes back, so the system
    /// is told so once and the video stops.
    @Test func aPlayerThatDoesNotComeBackInTimeStopsIt() async throws {
        let (root, model) = try await preview()
        defer { try? FileManager.default.removeItem(at: root) }
        let floating = FloatingVideo()
        floating.restoreTimeout = .milliseconds(200)
        floating.float(model)
        let answers = Answers()
        floating.restore(model) { answers.given.append($0) }
        #expect(await waitFor(timeout: .seconds(5)) { model.closed }, "it was not stopped")
        #expect(answers.given == [false])
        #expect(floating.restoring == nil, "a late player would show a closed preview")
        floating.shown(model)
        #expect(answers.given == [false])
    }

    @Test func anotherFloatingVideoReplacesIt() async throws {
        let (rootA, first) = try await preview()
        let (rootB, second) = try await preview()
        defer { try? FileManager.default.removeItem(at: rootA); try? FileManager.default.removeItem(at: rootB); second.close() }
        let floating = FloatingVideo()
        floating.float(first)
        floating.float(second)
        #expect(first.closed && !second.closed)
        #expect(floating.holds(second))
        floating.end()
        #expect(second.closed && !floating.holds(second))
    }

    /// Sound alone next, or one that will not open: the player comes back
    /// without the system asking, and the video is no longer floating.
    @Test func bringingItBackShowsThePlayerWithoutAsking() async throws {
        let (root, model) = try await preview()
        defer { try? FileManager.default.removeItem(at: root); model.close() }
        let floating = FloatingVideo()
        floating.float(model)
        floating.bringBack(model)
        #expect(floating.restoring?.model === model)
        #expect(!floating.holds(model) && !model.closed)
        // The window's own stop afterwards stops nothing.
        floating.stopped(model, restored: false)
        #expect(!model.closed)
        // And a restore asked after that is refused at once.
        let answers = Answers()
        floating.restore(model) { answers.given.append($0) }
        #expect(answers.given == [false])
    }

    /// Every window's root watches the same floating video: the first to
    /// see a request shows the player, and no other window does.
    @Test func onlyOneWindowShowsThePlayerAgain() async throws {
        let (root, model) = try await preview()
        defer { try? FileManager.default.removeItem(at: root); model.close() }
        let floating = FloatingVideo()
        let first = UUID(), second = UUID()
        #expect(floating.restoring(for: first) == nil)
        floating.float(model)
        floating.restore(model) { _ in }
        #expect(floating.restoring(for: first)?.model === model)
        #expect(floating.restoring(for: second) == nil, "a second window showed it too")
        #expect(floating.restoring(for: first)?.model === model, "asking again keeps the claim")
        // Only the window showing it can let it go.
        floating.dismissRestoring(for: second)
        #expect(floating.restoring != nil)
        floating.dismissRestoring(for: first)
        #expect(floating.restoring == nil)
        // A new request is claimed afresh, by whichever window asks first.
        floating.float(model)
        floating.bringBack(model)
        #expect(floating.restoring(for: second)?.model === model)
        #expect(floating.restoring(for: first) == nil)
    }

    @Test func aPreviewThatFloatsSaysSo() async throws {
        let (root, store) = try await { () async throws -> (URL, LibraryStore) in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("FloatingVideo-\(UUID())")
            return (root, try LibraryStore(directory: root.appendingPathComponent("Library")))
        }()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Clip.m4a")
        try await SyntheticDocuments.taggedAudio(seconds: 4, title: "Clip").write(to: source)
        let made = try await FileItemImporter(store: store).importFile(at: source)
        let summary = try #require(try await store.items(in: .all).first { $0.id == made.id })
        let floating = FloatingVideo()
        let model = FilePreviewModel(request: FilePreviewRequest(summary: summary))
        model.muted = true
        await model.start(in: store, floating: floating)
        defer { model.close() }
        #expect(!model.isFloating)
        floating.float(model)
        #expect(model.isFloating)
        floating.bringBack(model)
        #expect(!model.isFloating)
    }
}
