import Foundation

/// Document Tools after the 2026-11-26 review. Their keys are the block marked
/// "Document Tools review" in the en/fr/es `Localizable.strings`;
/// `LocalizationTests` reads this file too.
extension L10n {
    /// The Edit card's name in a note, which is not a PDF.
    static var utilitiesEditPages: String { tr("utilities.editPages") }
    /// Why Split and Clean Up Pages are switched off.
    static var utilitiesNeedsTwoPages: String { tr("utilities.needsTwoPages") }
    /// The small mark on a tool whose tile asks for a subscription.
    static var utilitiesProMark: String { tr("utilities.proMark") }
}
