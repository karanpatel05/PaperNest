import Foundation

/// Callouts. Their keys are the block marked "Callouts" in the en/fr/es
/// `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var calloutTitle: String { tr("callout.title") }
    static var calloutPlace: String { tr("callout.place") }
    static var calloutPoint: String { tr("callout.point") }
    static var calloutPointHint: String { tr("callout.pointHint") }
}
