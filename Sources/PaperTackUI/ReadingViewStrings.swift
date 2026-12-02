import Foundation

/// The reading view's words. Their keys are the block marked "Reading view"
/// in the en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var readingView: String { tr("readingview.title") }
    static var readingViewSmaller: String { tr("readingview.smaller") }
    static var readingViewLarger: String { tr("readingview.larger") }
    static func readingViewPage(_ number: Int) -> String { tr("readingview.page", number) }
    static var readingViewShowPage: String { tr("readingview.showpage") }
    static var readingViewUnreadable: String { tr("readingview.unreadable") }
    static var readingViewNoText: String { tr("readingview.notext") }
}
