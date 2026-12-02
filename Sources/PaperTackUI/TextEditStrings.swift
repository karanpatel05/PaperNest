import Foundation

/// The words of editing a PDF's own text. Their keys are the block marked
/// "Edit PDF text" in the en/fr/es `Localizable.strings`; `LocalizationTests`
/// reads this file too.
extension L10n {
    static var textEdit: String { tr("textedit.edit") }
    static var textEditAction: String { tr("textedit.action") }
    // Edit PDF pictures
    static var pictureEdit: String { tr("pictureedit.edit") }
    static var pictureRemove: String { tr("pictureedit.remove") }
}
