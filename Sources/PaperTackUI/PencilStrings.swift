import Foundation

/// Apple Pencil's double-tap and squeeze. Their keys are the block marked
/// "Pencil shortcuts" in the en/fr/es `Localizable.strings`;
/// `LocalizationTests` reads this file too.
extension L10n {
    static var pencilPalette: String { tr("pencil.palette") }
    static var pencilPaletteSettings: String { tr("pencil.palette.settings") }
}
