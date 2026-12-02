import Foundation

/// A recording's transcript. The keys are the block marked "Transcripts" in
/// the en/fr/es `Localizable.strings`.
extension L10n {
    static var transcriptTitle: String { tr("transcript.title") }
    /// What it does and where: on this device, a model downloaded the first time.
    static var transcriptPrivacy: String { tr("transcript.privacy") }
    static var transcriptLanguage: String { tr("transcript.language") }
    static var transcriptStart: String { tr("transcript.start") }
    static var transcriptPreparing: String { tr("transcript.preparing") }
    static var transcriptWorking: String { tr("transcript.working") }
    static var transcriptUnavailable: String { tr("transcript.unavailable") }
    static var transcriptUnsupported: String { tr("transcript.unsupported") }
    static var transcriptModelUnavailable: String { tr("transcript.modelUnavailable") }
    static var transcriptNoSpeech: String { tr("transcript.noSpeech") }
    static var transcriptFailed: String { tr("transcript.failed") }
    /// "Transcribed on this device in English (United States)."
    static func transcriptFooter(_ language: String) -> String { tr("transcript.footer", language) }
    static var transcriptEdited: String { tr("transcript.edited") }
    static var transcriptAgain: String { tr("transcript.again") }
    static var transcriptAgainConfirm: String { tr("transcript.againConfirm") }
    static var transcriptDelete: String { tr("transcript.delete") }
    static var transcriptDeleteConfirm: String { tr("transcript.deleteConfirm") }
    static var transcriptShare: String { tr("transcript.share") }
    static var transcriptOptions: String { tr("transcript.options") }
    /// The panel's close button: back to the cover.
    static var transcriptHide: String { tr("transcript.hide") }
    /// "Play from 1:05", for VoiceOver on a line's time.
    static func transcriptPlayFrom(_ time: String) -> String { tr("transcript.playFrom", time) }
    /// "Line at 1:05", for VoiceOver on a line's words.
    static func transcriptLineAt(_ time: String) -> String { tr("transcript.lineAt", time) }
}
