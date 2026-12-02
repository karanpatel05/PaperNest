import Foundation

/// Find & Redact. Their keys are the block marked "Find and redact" in the
/// en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var findRedactTitle: String { tr("findRedact.title") }
    static var findRedactQuery: String { tr("findRedact.query") }
    static var findRedactPatterns: String { tr("findRedact.patterns") }
    static var findRedactEmails: String { tr("findRedact.emails") }
    static var findRedactPhones: String { tr("findRedact.phones") }
    // The block "Find and redact: more patterns".
    static var findRedactDates: String { tr("findRedact.dates") }
    static var findRedactCards: String { tr("findRedact.cards") }
    static var findRedactSocialSecurity: String { tr("findRedact.socialSecurity") }
    static var findRedactSearch: String { tr("findRedact.search") }
    static func findRedactSearching(_ page: Int, _ count: Int) -> String { tr("findRedact.searching", page, count) }
    static func findRedactSummary(_ matches: Int, _ pages: Int) -> String { tr("findRedact.summary", matches, pages) }
    static func findRedactPage(_ number: Int) -> String { tr("findRedact.page", number) }
    static func findRedactPageMatches(_ count: Int) -> String { tr("findRedact.pageMatches", count) }
    static var findRedactPreview: String { tr("findRedact.preview") }
    static var findRedactNone: String { tr("findRedact.none") }
    static var findRedactNoText: String { tr("findRedact.noText") }
    static var findRedactMarks: String { tr("findRedact.marks") }
    static func findRedactApply(_ count: Int) -> String { tr("findRedact.apply", count) }
    static func findRedactConfirmTitle(_ count: Int) -> String { tr("findRedact.confirm.title", count) }
    static var findRedactConfirm: String { tr("findRedact.confirm") }
    static func findRedactApplying(_ page: Int, _ count: Int) -> String { tr("findRedact.applying", page, count) }
    static func findRedactDone(_ count: Int) -> String { tr("findRedact.done", count) }
    static var findRedactFailed: String { tr("findRedact.failed") }
}
