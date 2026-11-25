import Foundation

/// Extract Audio and Convert to M4A in a media file's Info sheet. The keys
/// are the block marked "Audio extraction" in the en/fr/es
/// `Localizable.strings`.
extension L10n {
    static var audioExtract: String { tr("audio.extract") }
    static var audioConvert: String { tr("audio.convert") }
    static var audioWorking: String { tr("audio.working") }
    /// "Saved as “Harbour clip (Audio)”, next to this file."
    static func audioSaved(_ name: String) -> String { tr("audio.saved", name) }
    static var audioFailed: String { tr("audio.failed") }
    static var audioNoSound: String { tr("audio.noSound") }
    /// "Harbour clip (Audio)": the new item's name.
    static func audioExtractedName(_ name: String) -> String { tr("audio.extractedName", name) }
}
