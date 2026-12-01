#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// Picture in picture on the Mac, as far as it goes without putting a window
/// on this Mac's screen: the player's video view, hosted in a window that is
/// never shown, puts the player's own layer in it, picture in picture is
/// made from that layer, and the preview wires it to the floating video. The
/// system's own start, stop and window are not driven here (they were
/// measured once, by hand; see TEST_MATRIX "Picture in picture on the Mac").
@MainActor @Suite(.serialized) struct PictureInPictureMacTests {
    /// Records the answers the system is given.
    private final class Answers { var given: [Bool] = [] }

    private func host(_ playback: MediaPlayback) -> (NSWindow, NSHostingView<AnyView>) {
        let view = AnyView(MediaPlayerView(playback: playback, name: "Clip", summary: nil,
                                           showsTranscript: .constant(false), queueBar: nil))
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 640, height: 520)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (window, host)
    }

    @Test func theVideoViewMakesPictureInPictureAndThePreviewTakesItToTheFloatingVideo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PiPMac-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(directory: root.appendingPathComponent("Library"))
        let source = root.appendingPathComponent("Clip.mov")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await SyntheticMedia.movieWithSound(seconds: 4).write(to: source)
        let made = try await FileItemImporter(store: store).importFile(at: source)
        let summary = try #require(try await store.items(in: .all).first { $0.id == made.id })

        let floating = FloatingVideo()
        let model = FilePreviewModel(request: FilePreviewRequest(summary: summary))
        model.muted = true
        await model.start(in: store, floating: floating)
        defer { model.close() }
        let playback = try #require(model.player)
        #expect(playback.hasVideo)
        #expect(playback.pictureInPicture == nil, "made before the video was on screen")

        let (window, host) = host(playback)
        #expect(await waitFor(timeout: .seconds(5)) { playback.pictureInPicture != nil },
                "the video view, in a window, did not lead to picture in picture")
        #expect(PictureInPicture.isSupported, "this Mac reports no picture in picture")
        #expect(playback.playerLayer.player === playback.player)
        #expect(playback.playerLayer.superlayer != nil, "the player's own layer is not in the video view")
        let pip = try #require(playback.pictureInPicture)
        #expect(pip.onStart != nil && pip.onRestore != nil && pip.onStop != nil, "the preview did not wire it")
        #expect(!pip.isActive)

        // The system starts it: the preview floats, and the player steps aside.
        pip.onStart?()
        #expect(model.isFloating && floating.holds(model))
        window.contentView = nil

        // Asked back: one window's root shows the player; the system is told
        // once the video is on screen again.
        let answers = Answers()
        pip.onRestore? { answers.given.append($0) }
        let mine = UUID()
        #expect(floating.restoring(for: mine)?.model === model)
        #expect(answers.given.isEmpty)
        let (again, _) = self.host(playback)
        #expect(await waitFor(timeout: .seconds(5)) { answers.given == [true] }, "the player shown again was not reported")
        #expect(!model.isFloating && !model.closed)
        pip.onStop?(true)
        #expect(!model.closed, "stopping after being shown again closed the preview")
        again.contentView = nil
        _ = host
    }
}
#endif
