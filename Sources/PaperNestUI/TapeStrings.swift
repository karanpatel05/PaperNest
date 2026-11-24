import Foundation

/// Tape's words. Their keys are the block marked "Tape" in the en/fr/es
/// `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var highlighterTape: String { tr("tape.style") }
    static var tape: String { tr("tape.strip") }
    static var tapeHidden: String { tr("tape.hidden") }
    static var tapeShown: String { tr("tape.shown") }
}
