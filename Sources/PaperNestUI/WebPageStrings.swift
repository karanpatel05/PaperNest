import Foundation

/// Import → Web Page…: a page opened privately and saved as a PDF. The keys
/// are the block marked "Web page" in the en/fr/es `Localizable.strings`.
extension L10n {
    /// Import's third choice.
    static var importWebPage: String { tr("import.webPage") }
    static var webPageTitle: String { tr("webPage.title") }
    static var webPageAddress: String { tr("webPage.address") }
    static var webPageStartTitle: String { tr("webPage.start") }
    /// That pages open privately, under the start.
    static var webPagePrivacy: String { tr("webPage.privacy") }
    static var webPageNotAnAddress: String { tr("webPage.notAnAddress") }
    static var webPageSave: String { tr("webPage.save") }
    static var webPageSaveFailed: String { tr("webPage.saveFailed") }
    static var webPageFailed: String { tr("webPage.failed") }
    static var webPageNotSecure: String { tr("webPage.notSecure") }
    static var webPageDownload: String { tr("webPage.download") }
    /// An address WebKit will not open, such as one on a restricted port.
    static var webPageBlocked: String { tr("webPage.blocked") }
    static var webPageBack: String { tr("webPage.back") }
    static var webPageForward: String { tr("webPage.forward") }
    static var webPageReload: String { tr("webPage.reload") }
    static var webPageStop: String { tr("webPage.stop") }
    static var webPageClear: String { tr("webPage.clear") }
    /// A saved page with no title and no host.
    static var webPageUntitled: String { tr("webPage.untitled") }
}
