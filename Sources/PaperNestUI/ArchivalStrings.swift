import Foundation

/// Archival PDF (PDF/A-2b) export. Its keys are the block marked "Archival
/// PDF" in the en/fr/es `Localizable.strings`; `LocalizationTests` reads
/// this file too.
extension L10n {
    static var archivalTitle: String { tr("archival.title") }
    static var archivalNote: String { tr("archival.note") }
    static var archivalRestricted: String { tr("archival.restricted") }
    static var archivalNotPossible: String { tr("archival.notPossible") }
    static var archivalCheckFailed: String { tr("archival.checkFailed") }
}
