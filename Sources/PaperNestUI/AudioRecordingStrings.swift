import Foundation

/// Audio recordings in notebooks and documents. Their keys are the block
/// marked "Audio recording" in the en/fr/es `Localizable.strings`;
/// `LocalizationTests` reads this file too.
extension L10n {
    static var recordAudio: String { tr("recording.record") }
    static var recordingStopMenu: String { tr("recording.stopMenu") }
    static var recordingsMenu: String { tr("recording.list") }
    static var recordingsTitle: String { tr("recording.title") }
    static var recordingsEmptyTitle: String { tr("recording.empty.title") }
    static var recordingsEmptyMessage: String { tr("recording.empty.message") }
    static func recordingName(_ number: Int) -> String { tr("recording.name", number) }
    static func recordingLive(_ elapsed: String) -> String { tr("recording.live", elapsed) }
    static var recordingStop: String { tr("recording.stop") }
    static var recordingPlay: String { tr("recording.play") }
    static var recordingPause: String { tr("recording.pause") }
    static var recordingPlaying: String { tr("recording.playing") }
    static var recordingPaused: String { tr("recording.paused") }
    static var recordingDelete: String { tr("recording.delete") }
    static func recordingDeleteTitle(_ name: String) -> String { tr("recording.delete.title", name) }
    static var recordingDeleteMessage: String { tr("recording.delete.message") }
    static var recordingMicrophoneDenied: String { tr("recording.microphoneDenied") }
    static var recordingFailed: String { tr("recording.failed") }
    static var recordingCannotPlay: String { tr("recording.cannotPlay") }
    /// Its block is "Recording sync".
    static var recordingInICloud: String { tr("recording.inICloud") }
    // Playing with the notes: the block marked "Recording replay".
    static var replayWithNotes: String { tr("replay.withNotes") }
    static var replayInkLabel: String { tr("replay.ink") }
    static func replayWritten(_ written: Int, _ total: Int) -> String { tr("replay.written", written, total) }
}
