import Foundation

/// Filling the blanks of a form printed flat. Their keys are the block
/// marked "Field fill" in the en/fr/es `Localizable.strings`;
/// `LocalizationTests` reads this file too.
extension L10n {
    static var fieldFillFind: String { tr("fieldfill.find") }
    static var fieldFillLooking: String { tr("fieldfill.looking") }
    static var fieldFillHint: String { tr("fieldfill.hint") }
    static var fieldFillNone: String { tr("fieldfill.none") }
    static var fieldFillFailed: String { tr("fieldfill.failed") }
    static var fieldFillField: String { tr("fieldfill.field") }
    static var fieldFillCheckbox: String { tr("fieldfill.checkbox") }
    static var fieldFillTypeHint: String { tr("fieldfill.typeHint") }
    static var fieldFillTickHint: String { tr("fieldfill.tickHint") }
    static func fieldFillCount(_ count: Int) -> String { tr("fieldfill.count", count) }
}
