import Foundation

/// The player an audio or video file opens in. The keys are the blocks
/// marked "Media player" and "Media resume" in the en/fr/es
/// `Localizable.strings`.
extension L10n {
    static var mediaPlay: String { tr("media.play") }
    static var mediaPause: String { tr("media.pause") }
    static var mediaBack: String { tr("media.back15") }
    static var mediaForward: String { tr("media.forward15") }
    static var mediaSpeed: String { tr("media.speed") }
    static var mediaFill: String { tr("media.fill") }
    static var mediaVideo: String { tr("media.video") }
    static var mediaPosition: String { tr("media.position") }
    /// "0:15 of 0:20", for VoiceOver on the scrubber.
    static func mediaPositionValue(_ elapsed: String, _ duration: String) -> String {
        tr("media.position.value", elapsed, duration)
    }
    static var mediaElapsed: String { tr("media.elapsed") }
    static var mediaRemaining: String { tr("media.remaining") }
    /// "Picked up at 12:34": where a file was left, and opened again.
    static func mediaResumedAt(_ time: String) -> String { tr("media.resumedAt", time) }
    static var mediaStartOver: String { tr("media.startOver") }
    static var mediaFailed: String { tr("media.failed") }
    static var mediaFailedDescription: String { tr("media.failed.description") }
}
