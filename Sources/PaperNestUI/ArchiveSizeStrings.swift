import Foundation

/// Export as ZIP's size choice. Keys: the block marked "Archive size" in the
/// en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var archiveSizeTitle: String { tr("archive.size.title") }
    static var archiveSizeOriginal: String { tr("archive.size.original") }
    static var archiveSizeRule: String { tr("archive.size.rule") }
    static var archiveSizeNoGain: String { tr("archive.size.nogain") }
}
