import Foundation

/// Date fields in Fill Form, and what a form's own scripts become. The keys
/// are the block marked "Form dates" in the en/fr/es `Localizable.strings`.
extension L10n {
    static var formDateChoose: String { tr("form.date.choose") }
    /// The date picker's own name, for VoiceOver.
    static var formDateLabel: String { tr("form.date.label") }
    /// Under the picker: the text the field gets, in the form's pattern.
    static func formDateWrittenAs(_ text: String) -> String { tr("form.date.writtenAs", text) }
    static var formDateClear: String { tr("form.date.clear") }
    /// Under text that is no date in the form's pattern; the pattern itself.
    static func formDateNotADate(_ pattern: String) -> String { tr("form.date.notADate", pattern) }
    /// Fill Form, for a form with scripts of its own.
    static var formScriptsDropped: String { tr("form.scripts.dropped") }
    /// The export sheet, under "fields are kept", when its rewrite drops them.
    static var exportFormScriptsDropped: String { tr("export.form.scriptsDropped") }
}
