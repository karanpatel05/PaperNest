import Foundation

/// Filled shapes. Their keys are the block marked "Shape fill" in the
/// en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var shapeFill: String { tr("shapeFill.title") }
    static var shapeFillNone: String { tr("shapeFill.none") }
    static var shapeFillLight: String { tr("shapeFill.light") }
    static var shapeFillSolid: String { tr("shapeFill.solid") }
}
