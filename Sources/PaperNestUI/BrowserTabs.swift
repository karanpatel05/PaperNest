import Foundation
import Observation
import PaperNestCore
import WebKit

/// The browser window's tabs (owner, 2026-12-01: "Web browser should be
/// build tab and history").
///
/// Every tab of a window shares one private website data store, so a site
/// signed into in one tab is signed in in the others, and nothing is kept
/// once the window closes (`WKWebsiteDataStore.nonPersistent()` makes a new
/// store each time it is called, so tabs made separately would each have
/// their own). A link that asks for a new window opens a tab, made with the
/// configuration WebKit hands over, so the page that opened it can still
/// reach it. A tab closed while a file it asked for is still arriving goes
/// from the strip but keeps the download, which stays in the tray until it
/// ends; closing the window stops everything.
@MainActor @Observable final class BrowserTabs {
    private(set) var tabs: [WebPageModel] = []
    private(set) var selectedID: UUID
    /// Closed tabs still bringing in a file.
    private(set) var retired: [WebPageModel] = []
    @ObservationIgnored let dataStore = WKWebsiteDataStore.nonPersistent()
    /// Where pages' downloads go, set once the browser has its library.
    @ObservationIgnored var library: LibraryModel? {
        didSet { for page in pages { page.library = library } }
    }
    /// Where every tab's loaded pages are recorded.
    @ObservationIgnored var history: BrowserHistory? {
        didSet { for page in pages { page.history = history } }
    }

    init() {
        selectedID = UUID()
        let first = makeTab()
        tabs = [first]
        selectedID = first.id
    }

    var selected: WebPageModel { tabs.first { $0.id == selectedID } ?? tabs[0] }

    /// Every page with downloads to show: the tabs, then closed ones still
    /// bringing a file in.
    var pages: [WebPageModel] { tabs + retired }

    /// A new tab after the one on show, shown. `configuration` is WebKit's,
    /// for a page that asked for a new window.
    @discardableResult
    func newTab(configuration: WKWebViewConfiguration? = nil) -> WebPageModel {
        let tab = makeTab(configuration)
        tab.openedByPage = configuration != nil
        let after = tabs.firstIndex { $0.id == selectedID }.map { $0 + 1 } ?? tabs.endIndex
        tabs.insert(tab, at: after)
        selectedID = tab.id
        return tab
    }

    func select(_ tab: WebPageModel) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        selectedID = tab.id
    }

    /// Closes `tab`; the one next to it is shown. The last tab closed leaves
    /// a new empty one: the window stays until it is closed itself.
    func close(_ tab: WebPageModel) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: index)
        if tab.isBringingFilesIn {
            tab.retire()
            retired.append(tab)
        } else {
            tab.close()
        }
        if tabs.isEmpty { tabs = [makeTab()] }
        if tab.id == selectedID { selectedID = tabs[min(index, tabs.count - 1)].id }
    }

    /// The window is closing: every tab and every download stops.
    func closeAll() {
        for page in pages { page.close() }
    }

    private func makeTab(_ configuration: WKWebViewConfiguration? = nil) -> WebPageModel {
        let tab = WebPageModel(configuration: configuration, dataStore: dataStore)
        tab.library = library
        tab.history = history
        tab.openInNewTab = { [weak self] configuration in
            self?.newTab(configuration: configuration).webView
        }
        return tab
    }
}
