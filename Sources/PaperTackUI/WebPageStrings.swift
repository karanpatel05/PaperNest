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
    /// The heading over the sheet's downloads.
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
    // The browser in a window of its own: where a saved page went.
    static func webPageSavedIn(_ name: String, _ folder: String) -> String { tr("webPage.savedIn", name, folder) }
    static func webPageSavedLibrary(_ name: String) -> String { tr("webPage.savedLibrary", name) }
    // Tabs.
    static var webTabNew: String { tr("webTab.new") }
    static var webTabUntitled: String { tr("webTab.untitled") }
    static func webTabClose(_ title: String) -> String { tr("webTab.close", title) }
    /// The phone's bottom bar: the browser's tab, a place of its own.
    static var webSectionTab: String { tr("webSection.tab") }
    // History.
    static var webHistoryTitle: String { tr("webHistory.title") }
    static var webHistoryEmpty: String { tr("webHistory.empty") }
    static var webHistoryClear: String { tr("webHistory.clear") }
    static var webHistoryClearAsk: String { tr("webHistory.clearAsk") }
    static var webHistoryClearMessage: String { tr("webHistory.clearMessage") }
    static var webHistoryRemove: String { tr("webHistory.remove") }
    static var webHistoryToday: String { tr("webHistory.today") }
    static var webHistoryYesterday: String { tr("webHistory.yesterday") }
    // Bookmarks.
    static var webBookmarksTitle: String { tr("webBookmarks.title") }
    static var webBookmarksEmpty: String { tr("webBookmarks.empty") }
    static var webBookmarksAdd: String { tr("webBookmarks.add") }
    static var webBookmarksRemoveThis: String { tr("webBookmarks.removeThis") }
    static var webBookmarksRemove: String { tr("webBookmarks.remove") }
    static var webBookmarksRenameTitle: String { tr("webBookmarks.renameTitle") }
    static var webBookmarksImport: String { tr("webBookmarks.import") }
    static var webBookmarksImportHint: String { tr("webBookmarks.importHint") }
    static func webBookmarksImported(_ count: Int) -> String { tr("webBookmarks.imported", count) }
    static var webBookmarksImportNone: String { tr("webBookmarks.importNone") }
    static var webBookmarksImportFailed: String { tr("webBookmarks.importFailed") }

    // Web downloads: the block marked "Web downloads".
    static func webDownloadAsk(_ name: String) -> String { tr("webDownload.ask", name) }
    static var webDownloadAskMessage: String { tr("webDownload.askMessage") }
    static var webDownloadConfirm: String { tr("webDownload.confirm") }
    /// "1.2 MB of 3 MB".
    static func webDownloadProgress(_ received: String, _ total: String) -> String { tr("webDownload.progress", received, total) }
    static var webDownloadAdding: String { tr("webDownload.adding") }
    static func webDownloadSavedIn(_ folder: String) -> String { tr("webDownload.savedIn", folder) }
    static var webDownloadSavedLibrary: String { tr("webDownload.savedLibrary") }
    static var webDownloadPassword: String { tr("webDownload.password") }
    static var webDownloadFailed: String { tr("webDownload.failed") }
    static var webDownloadNotAdded: String { tr("webDownload.notAdded") }
    static var webDownloadCancelled: String { tr("webDownload.cancelled") }
    static var webDownloadCancel: String { tr("webDownload.cancel") }
    static var webDownloadOpen: String { tr("webDownload.open") }
    /// A downloaded file whose server gave no usable name.
    static var webDownloadUntitled: String { tr("webDownload.untitled") }
}
