import Foundation

/// Find's options. Their keys are the block marked "Find options" in the
/// en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var findOptions: String { tr("find.options") }
    static var findMatchCase: String { tr("find.matchCase") }
    static var findWholeWords: String { tr("find.wholeWords") }
    static var findOptionsNone: String { tr("find.optionsNone") }
}
