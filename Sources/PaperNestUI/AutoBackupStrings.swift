import Foundation

/// Automatic backup in Settings. Their keys are the block marked "Automatic
/// backup" in the en/fr/es `Localizable.strings`; `LocalizationTests` reads
/// this file too.
extension L10n {
    static var autoBackupTitle: String { tr("autoBackup.title") }
    static var autoBackupOff: String { tr("autoBackup.off") }
    static var autoBackupDaily: String { tr("autoBackup.daily") }
    static var autoBackupWeekly: String { tr("autoBackup.weekly") }
    static var autoBackupFolder: String { tr("autoBackup.folder") }
    static var autoBackupNoFolder: String { tr("autoBackup.noFolder") }
    static var autoBackupChooseFolder: String { tr("autoBackup.chooseFolder") }
    static var autoBackupNow: String { tr("autoBackup.now") }
    static var autoBackupRunning: String { tr("autoBackup.running") }
    static func autoBackupLast(_ when: String) -> String { tr("autoBackup.last", when) }
    static var autoBackupNever: String { tr("autoBackup.never") }
    static var autoBackupFailed: String { tr("autoBackup.failed") }
    static var autoBackupFolderMissing: String { tr("autoBackup.folderMissing") }
    static var autoBackupFooter: String { tr("autoBackup.footer") }
}
