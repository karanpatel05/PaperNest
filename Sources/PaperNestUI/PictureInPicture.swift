#if os(iOS)
import AVKit
import Observation

/// A video's picture in picture: the system's floating window, made from the
/// player's own layer, over PaperNest and other apps.
///
/// Made once the video view has put the layer on screen (the system will not
/// start from a layer that is not in a window). It also starts by itself when
/// the person leaves the app while a video plays. What happens around it (the
/// player stepping aside, coming back) is the owner's, through the three
/// calls below; this only reports what the system did.
@MainActor @Observable final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    /// Whether this device can float a video at all. False on the iPhone
    /// Simulator (probed 2026-11-25); true on the iPad Simulator and devices.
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

    init?(layer: AVPlayerLayer) {
        guard Self.isSupported, let controller = AVPictureInPictureController(playerLayer: layer) else { return nil }
        super.init()
        self.controller = controller
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        possibleObservation = Self.observePossible(of: controller, for: self)
    }

    func start() {
        failed = false
        controller?.startPictureInPicture()
    }

    func stop() {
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
    }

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
            if let onRestore { onRestore(answer) } else { answer(true) }
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = false
            let restored = restoreAsked
            restoreAsked = false
            onStop?(restored)
        }
    }
}
#endif
