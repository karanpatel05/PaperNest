import AVKit
import Observation
#if os(macOS)
import AppKit
#endif

/// A video's picture in picture: the system's floating window, made from the
/// player's own layer, over PaperTack and other apps.
///
/// Made once the video view has put the layer on screen (the system will not
/// start from a layer that is not in a window). On iPhone and iPad it also
/// starts by itself when the person leaves the app while a video plays; the
/// Mac has no such start. What happens around it (the player stepping aside,
/// coming back) is the owner's, through the three calls below; this only
/// reports what the system did.
///
/// On the Mac, measured 2026-11-30: it keeps playing once the layer has left
/// its window, but asked to stop it then does nothing, until the layer is in
/// a window on screen again. So there `stop()` takes the player off the
/// layer, which ends it at once, and gives it back when it has stopped; and
/// `tearDown()`, which drops the controller, closes its window too.
@MainActor @Observable final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    /// Whether this device can float a video at all. False on the iPhone
    /// Simulator (probed 2026-11-25); true on the iPad Simulator, devices and
    /// this Mac (2026-11-30).
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// The system would start it now: a video is loaded and showing.
    private(set) var isPossible = false
    /// The video is in the floating window, from the moment it starts to go.
    private(set) var isActive = false
    /// The last start failed; said under the player until the next try.
    private(set) var failed = false

    /// It has started: the owner may now put its player away.
    @ObservationIgnored var onStart: (() -> Void)?
    /// The person asked for the player back. The owner shows it, then calls
    /// the handler once: true when the video is on screen again.
    @ObservationIgnored var onRestore: ((@escaping (Bool) -> Void) -> Void)?
    /// It has stopped; `restored` when the player was asked back first.
    @ObservationIgnored var onStop: ((_ restored: Bool) -> Void)?

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    @ObservationIgnored private var restoreAsked = false
    #if os(macOS)
    @ObservationIgnored private let layer: AVPlayerLayer
    /// The player taken off the layer to stop, given back after.
    @ObservationIgnored private var detached: AVPlayer?
    #endif

    init?(layer: AVPlayerLayer) {
        guard Self.isSupported, let controller = AVPictureInPictureController(playerLayer: layer) else { return nil }
        #if os(macOS)
        self.layer = layer
        #endif
        super.init()
        self.controller = controller
        controller.delegate = self
        #if os(iOS)
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        possibleObservation = Self.observePossible(of: controller, for: self)
    }

    func start() {
        failed = false
        controller?.startPictureInPicture()
    }

    func stop() {
        #if os(macOS)
        // Asked the usual way, it would wait for the layer to be on screen
        // again, which may not happen (the list moved on to sound alone).
        if isActive, let player = layer.player {
            detached = player
            layer.player = nil
            return
        }
        #endif
        controller?.stopPictureInPicture()
    }

    /// Ends it for good: the window goes and nothing is called back.
    func tearDown() {
        onStart = nil
        onRestore = nil
        onStop = nil
        controller?.stopPictureInPicture()
        controller?.delegate = nil
        controller = nil
        possibleObservation = nil
        isActive = false
        isPossible = false
        #if os(macOS)
        giveBackPlayer()
        #endif
    }

    #if os(macOS)
    private func giveBackPlayer() {
        guard let detached else { return }
        if layer.player == nil { layer.player = detached }
        self.detached = nil
    }
    #endif

    /// Watches whether it could start, made outside the main actor: the
    /// system may report it from any queue. It reads the answer, then hands
    /// it to the main actor.
    nonisolated private static func observePossible(of controller: AVPictureInPictureController,
                                                    for owner: PictureInPicture) -> NSKeyValueObservation {
        controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak owner] controller, _ in
            let possible = controller.isPictureInPicturePossible
            Task { @MainActor in owner?.isPossible = possible }
        }
    }

    // MARK: The system's calls, on the main thread

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = true
            restoreAsked = false
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { onStart?() }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: any Error) {
        MainActor.assumeIsolated {
            isActive = false
            failed = true
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
                                                completionHandler: @escaping (Bool) -> Void) {
        // The system calls this on the main thread and wants its handler
        // called once, from there; it is not shared with anything else.
        nonisolated(unsafe) let answer = completionHandler
        MainActor.assumeIsolated {
            restoreAsked = true
            #if os(macOS)
            // Asked for the player back from the floating window: PaperTack
            // comes to the front to show it.
            NSApplication.shared.activate()
            #endif
            if let onRestore { onRestore(answer) } else { answer(true) }
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = false
            let restored = restoreAsked
            restoreAsked = false
            #if os(macOS)
            giveBackPlayer()
            #endif
            onStop?(restored)
        }
    }
}
