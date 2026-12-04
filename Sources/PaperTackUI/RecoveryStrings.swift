import Foundation

/// A full disk during import, export or backup, said as one. Their keys are
/// the block marked "Recovery" in the en/fr/es `Localizable.strings`;
/// `LocalizationTests` reads this file too.
extension L10n {
    static var importNoSpace: String { tr("error.import.noSpace") }
    static var exportNoSpace: String { tr("export.noSpace") }
    static var autoBackupNoSpace: String { tr("autoBackup.noSpace") }
}
