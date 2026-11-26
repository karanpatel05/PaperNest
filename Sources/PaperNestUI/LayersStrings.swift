import Foundation

/// PDF layers. Their keys are the block marked "PDF layers" in the en/fr/es
/// `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var layersTitle: String { tr("layers.title") }
    static var layersEmpty: String { tr("layers.empty") }
    static var layersEmptyDetail: String { tr("layers.empty.detail") }
    static var layersMissing: String { tr("layers.missing") }
    static func layersUnnamed(_ number: Int) -> String { tr("layers.unnamed", number) }
    static var layersLockedLayer: String { tr("layers.locked") }
    static var layersReset: String { tr("layers.reset") }
    static var layersCannotChange: String { tr("layers.cannotChange") }
    static var layersFailed: String { tr("layers.failed") }
    static var layersNote: String { tr("layers.note") }
}
