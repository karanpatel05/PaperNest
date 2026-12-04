import Foundation

/// `-PaperTackDebugFullDisk YES`, debug builds only: the disk behaves as if
/// it were full for what a full disk stops. Every original written (an
/// import, a backup restored, a picture placed) and every export's working
/// folder (export, Export All, the bulk export, automatic backup) is refused
/// with `ENOSPC`, as a full disk refuses it. So the "not enough space"
/// messages can be seen and checked in each language without filling a
/// disk.
///
/// The refusal takes the whole real path: `StoreError.isOutOfSpace`, the
/// importers' and the exporter's mapping, and each screen's message. The
/// library still opens and its database still saves. In a release build
/// this does nothing.
public enum DebugFullDisk {
    public static let key = "PaperTackDebugFullDisk"

    /// Throws `ENOSPC` when the option is on; `defaults` is the launch
    /// arguments' domain in the app.
    public static func refuseWriteIfAsked(_ defaults: UserDefaults = .standard) throws {
        #if DEBUG
        if defaults.bool(forKey: key) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)) }
        #endif
    }
}
