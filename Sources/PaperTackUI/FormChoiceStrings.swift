import Foundation

/// Radio buttons and dropdowns in Fill Form. The keys are the block marked
/// "Form choices" in the en/fr/es `Localizable.strings`.
extension L10n {
    /// Under a folded list of options when none is chosen yet.
    static var formChoiceNone: String { tr("form.choice.none") }
    /// The chosen option, to VoiceOver and to tests.
    static var formChoiceSelected: String { tr("form.choice.selected") }
}
