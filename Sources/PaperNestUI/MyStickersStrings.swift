import Foundation

/// Your own stickers from a lasso selection. Their keys are the block marked
/// "My stickers" in the en/fr/es `Localizable.strings`; `LocalizationTests`
/// reads this file too.
extension L10n {
    static var stickerSave: String { tr("myStickers.save") }
    static var stickerSaved: String { tr("myStickers.saved") }
    static var stickerMine: String { tr("myStickers.title") }
    static var stickerMineEmpty: String { tr("myStickers.empty") }
    static func stickerMineItem(_ number: Int) -> String { tr("myStickers.item", number) }
    static var stickerMineDelete: String { tr("myStickers.delete") }
}
