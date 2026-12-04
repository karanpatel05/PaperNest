import PaperTackCore
import PaperTackStore
import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The web browser: a place of its own in the library window, like Notes or
/// Files (owner, 2026-12-01: "Web browser should have separate section",
/// choosing "its own place", inside the main window on the Mac too). A tab
/// of the phone's bottom bar; a row of the iPad's and the Mac's sidebar,
/// shown in the main area. Nothing pops up over the library.
///
/// A web page opened privately and saved to the library as a PDF, its pages
/// laid out by the print system with the page's own print styles. Saving
/// asks where to keep the page and the browser stays, saying where it went.
/// Files a page offers are asked about, downloaded and added to the library
/// (into the folder on show when Import → Web Page… was chosen in one),
/// listed under the page.
///
/// The window's tabs (`BrowserTabs`) are kept by the library window, so
/// pages, tabs and downloads stay as they were while another place is shown.
struct WebBrowserView: View {
    let session: LibrarySession
    /// The library window's tabs; they outlive this view.
    let tabs: BrowserTabs
    /// Where downloads go: the folder on show when Import → Web Page… was
    /// chosen in one; otherwise the library's top level.
    var downloadFolder: FolderID? = nil
    /// Shows a saved download in the library, leaving the browser.
    var open: ((ItemID) -> Void)? = nil
    /// Where the phone's bottom bar begins, in the window; `.infinity` where
    /// there is none. The browser's foot (its downloads) stays above it.
    var bottomBarTop: CGFloat = .infinity

    /// The library the browser keeps pages and files in: a model of its own,
    /// kept with the tabs (`BrowserTabs.library`), so the place to keep a
    /// page is asked here and downloads go to their own folder whatever the
    /// window shows next.
    @State private var library: LibraryModel?
    /// The browser's own bottom edge, in the window.
    @State private var bottomEdge: CGFloat = 0
    /// The tab on show.
    private var page: WebPageModel { tabs.selected }
    @State private var isSaving = false
    @State private var saveFailed = false
    /// History or the bookmarks, in place of the page.
    @State private var panel: BrowserPanel?
    /// The last page saved, until another page is opened.
    @State private var saved: LibraryModel.SavedWebPage?
    @FocusState private var addressFocused: Bool

    var body: some View {
        // In the library window's own navigation (its detail column), so no
        // navigation stack of its own. Split in three, to keep each chain of
        // modifiers short (CLAUDE.md).
        events(presentations(content))
    }

    private var content: some View {
        VStack(spacing: 0) {
            BrowserTabStrip(tabs: tabs) {
                // Up here on iPhone and iPad: the keyboard, up on an empty
                // tab, covers the bottom of the screen, and that is when a
                // page from the bookmarks or History is most wanted.
                #if os(iOS)
                bookmarksButton
                historyButton
                #endif
            }
            addressBar
            if let saved { savedLine(saved) }
            ProgressView(value: page.isLoading ? max(page.progress, 0.05) : 0)
                .progressViewStyle(.linear)
                .tint(Theme.accent)
                .opacity(page.isLoading ? 1 : 0)
                .accessibilityHidden(!page.isLoading)
                .accessibilityIdentifier("web-progress")
            ZStack {
                WebPageView(webView: page.webView)
                    #if os(macOS)
                    // At most its printed width, so what is seen is what is
                    // saved; narrower in a narrow window, and the saved
                    // pages are scaled to the paper.
                    .frame(maxWidth: WebPageModel.columnWidth)
                    #endif
                    .opacity(page.url == nil ? 0 : 1)
                    .accessibilityIdentifier("web-page")
                if page.url == nil, page.failure == nil { start }
                if let failure = page.failure { message(for: failure) }
                switch panel {
                case .history: BrowserHistoryView(history: .shared, open: openFromPanel)
                case .bookmarks: BrowserBookmarksView(bookmarks: .shared, open: openFromPanel)
                case nil: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if tabs.pages.contains(where: { !$0.downloads.isEmpty }) {
                Divider()
                WebDownloadTray(pages: tabs.pages, open: open)
            }
        }
        // Clear of the phone's bottom bar, which the column runs under.
        .padding(.bottom, max(0, bottomEdge - bottomBarTop))
        .background(Theme.libraryBackground)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottomEdge = $0 }
    }

    private func presentations(_ content: some View) -> some View {
        content
            .navigationTitle(page.title ?? L10n.transferWebBrowser)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // A tab of the phone's bottom bar, not a page pushed over Home:
            // the bar is the way to another place.
            .navigationBarBackButtonHidden(true)
            #endif
            .toolbar { toolbar }
            .alert(L10n.webPageSaveFailed, isPresented: $saveFailed) {
                Button(L10n.ok, role: .cancel) {}
            }
            // A file asked about by any tab, the one on show or not.
            .modifier(DownloadQuestionAlert(page: tabs.pages.first { $0.question != nil } ?? page))
            .modifier(BrowserLibraryPresentations(library: library))
    }

    private func events(_ content: some View) -> some View {
        content
            .onChange(of: addressFocused) { _, focused in page.isEditingAddress = focused }
            .onChange(of: page.url) { _, _ in saved = nil }
            .onChange(of: tabs.selectedID) { _, _ in
                saved = nil
                panel = nil
                // An empty tab made with New Tab is for typing an address; a
                // tab a link opened is already loading.
                addressFocused = page.url == nil && !page.openedByPage
            }
            .task(id: downloadFolder) {
                await session.bootstrap()
                let model: LibraryModel
                if let kept = tabs.library {
                    model = kept
                } else {
                    model = LibraryModel(session: session)
                    tabs.library = model
                    tabs.history = .shared
                }
                // Into the folder Import → Web Page… was chosen in, or the top level.
                if model.currentFolderID != downloadFolder {
                    if let downloadFolder { model.sidebarSelection = .folder(downloadFolder) } else { model.sidebarSelection = .all }
                }
                // The folders' names, for "Saved in “Clippings”".
                await model.reloadSidebar()
                library = model
                // History and the bookmarks, kept in the library.
                await BrowserHistory.shared.attach(session)
                await BrowserBookmarks.shared.attach(session)
                #if os(macOS)
                // Ready to type an address. Not on iPhone and iPad, where it
                // would raise the keyboard each time the place is shown; New
                // Tab still does.
                addressFocused = page.url == nil
                #endif
            }
            // Another device's visits and bookmarks, once sync brings them.
            .onChange(of: session.changeToken) { _, _ in
                Task {
                    await BrowserHistory.shared.reload()
                    await BrowserBookmarks.shared.reload()
                }
            }
    }

    /// Where the last page went.
    private func savedLine(_ saved: LibraryModel.SavedWebPage) -> some View {
        Label {
            Text(saved.folderName.map { L10n.webPageSavedIn(saved.name, $0) } ?? L10n.webPageSavedLibrary(saved.name))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        }
        .font(.app(.footnote))
        .foregroundStyle(Theme.primaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.lg)
        .padding(.bottom, Theme.Space.xs)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("web-saved")
    }

    /// The address, with Back and Forward before it on iPhone and iPad: the
    /// phone's bottom bar is the app's, and the keyboard would cover a bar of
    /// the browser's own there.
    private var addressBar: some View {
        HStack(spacing: Theme.Space.xxs) {
            #if os(iOS)
            backButton.modifier(BarButtonLook(enabled: page.canGoBack))
            forwardButton.modifier(BarButtonLook(enabled: page.canGoForward))
            #endif
            addressField
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.xs)
        .overlay(alignment: .bottomLeading) {
            if page.refusedAddress {
                Text(L10n.webPageNotAnAddress)
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, Theme.Space.lg)
                    .offset(y: 18)
                    .accessibilityIdentifier("web-refused")
            }
        }
        .padding(.bottom, page.refusedAddress ? 18 : 0)
    }

    private var addressField: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: page.url?.scheme == "https" ? "lock.fill" : "globe")
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            TextField(L10n.webPageAddress, text: Bindable(page).address)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .submitLabel(.go)
                #else
                .textFieldStyle(.plain)
                #endif
                .autocorrectionDisabled()
                .focused($addressFocused)
                .onSubmit {
                    page.go()
                    if !page.refusedAddress { addressFocused = false }
                }
                .accessibilityIdentifier("web-address")
            if !addressFocused, let url = page.url, WebAddress.isWebPage(url) {
                bookmarkStar(url)
            }
            if addressFocused, !page.address.isEmpty {
                // While typing: clear the field, to type a new address.
                Button { page.address = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityLabel(L10n.webPageClear)
                    .accessibilityIdentifier("web-clear")
            } else if page.isLoading {
                Button { page.webView.stopLoading() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(L10n.webPageStop)
                    .accessibilityIdentifier("web-stop")
            } else if page.url != nil {
                Button { page.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel(L10n.webPageReload)
                    .accessibilityIdentifier("web-reload")
            }
        }
        .font(.app(.body))
        .padding(.horizontal, Theme.Space.sm)
        .frame(minHeight: 44)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
    }

    /// Before any page: the bookmarks (owner, 2026-12-02: "Yes, start
    /// page"), newest first, to open with a tap, then what to type and how
    /// pages are kept. The bookmarks come first so they stay above the
    /// keyboard a new tab raises on a phone. Without bookmarks it is the
    /// words alone, in the middle.
    @ViewBuilder private var start: some View {
        let kept = BrowserBookmarks.shared.bookmarks
        if kept.isEmpty {
            // In the middle when the words fit. At the largest text sizes
            // they do not, and on their own the privacy note was cut off
            // after a few lines ("…The…", accessibility audit, 2026-12-04):
            // then they scroll.
            ViewThatFits(in: .vertical) {
                startWords
                ScrollView { startWords.frame(maxWidth: .infinity) }
                    .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            ScrollView {
                VStack(spacing: Theme.Space.lg) {
                    startBookmarks(kept)
                    startWords
                }
                .padding(.horizontal, Theme.Space.md)
                .padding(.top, Theme.Space.md)
                .padding(.bottom, Theme.Space.xl)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.libraryBackground)
        }
    }

    private var startWords: some View {
        VStack(spacing: Theme.Space.sm) {
            Image(systemName: "globe")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(L10n.webPageStartTitle)
                .font(.app(.headline))
                .foregroundStyle(Theme.primaryText)
            Text(L10n.webPagePrivacy)
                .font(.app(.footnote))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("web-privacy")
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: 420)
        .accessibilityElement(children: .combine)
    }

    /// The newest twelve; See All shows the rest in place of the page.
    private func startBookmarks(_ kept: [WebBookmark]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack {
                Text(L10n.webBookmarksTitle)
                    .font(.app(.headline))
                    .foregroundStyle(Theme.navy)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if kept.count > Self.startBookmarkCount {
                    Button(L10n.homeSeeAll) { panel = .bookmarks }
                        .font(.app(.subheadline))
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("web-start-bookmarks-all")
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Theme.Space.sm)], spacing: Theme.Space.sm) {
                ForEach(Array(kept.prefix(Self.startBookmarkCount).enumerated()), id: \.element.id) { index, bookmark in
                    startTile(bookmark, index: index)
                }
            }
        }
        .frame(maxWidth: 640)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-start-bookmarks")
    }

    private static let startBookmarkCount = 12

    /// A bookmark on the start page: the first letter of its site (no icon is
    /// fetched from it), its name and its site.
    private func startTile(_ bookmark: WebBookmark, index: Int) -> some View {
        let host = bookmark.url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? ""
        return Button { openFromPanel(bookmark.url) } label: {
            HStack(spacing: Theme.Space.sm) {
                Text(verbatim: host.first.map { String($0).uppercased() } ?? "•")
                    .font(.app(.headline))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.lavender, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: bookmark.title)
                        .font(.app(.subheadline).weight(.medium))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(2)
                    Text(verbatim: host)
                        .font(.app(.caption))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.sm)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card).strokeBorder(Theme.border, lineWidth: 1) }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(bookmark.title)
        .accessibilityHint(host)
        .accessibilityIdentifier("web-start-bookmark-\(index)")
    }

    private func message(for failure: WebPageModel.Failure) -> some View {
        let text: String = switch failure {
        case .notSecure: L10n.webPageNotSecure
        case .blocked: L10n.webPageBlocked
        case .other(let words): words
        }
        return AppEmptyState(title: L10n.webPageFailed, systemImage: "exclamationmark.triangle", description: text)
            .background(Theme.libraryBackground)
            .accessibilityIdentifier("web-failure")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button {
                Task { await save() }
            } label: {
                if isSaving { ProgressView() } else { Text(L10n.webPageSave) }
            }
            .disabled(!page.hasPage || page.isLoading || isSaving || page.failure != nil || library?.environment == nil)
            .accessibilityIdentifier("web-save")
        }
        #if os(macOS)
        ToolbarItemGroup(placement: .navigation) {
            backButton
            forwardButton
            historyButton
            bookmarksButton
        }
        #endif
    }

    /// A page chosen in History or the bookmarks: opened in the tab on show.
    private func openFromPanel(_ url: URL) {
        page.address = url.absoluteString
        page.go()
        panel = nil
    }

    /// The star in the address: keeps the page on show, or lets it go.
    private func bookmarkStar(_ url: URL) -> some View {
        let kept = BrowserBookmarks.shared.contains(url)
        return Button {
            BrowserBookmarks.shared.toggle(url, title: page.title)
        } label: {
            Image(systemName: kept ? "star.fill" : "star")
        }
        .foregroundStyle(kept ? Theme.accent : Theme.secondaryText)
        .accessibilityLabel(kept ? L10n.webBookmarksRemoveThis : L10n.webBookmarksAdd)
        .accessibilityValue(kept ? L10n.selectionOn : L10n.selectionOff)
        .help(kept ? L10n.webBookmarksRemoveThis : L10n.webBookmarksAdd)
        .accessibilityIdentifier("web-bookmark-toggle")
    }

    /// The bookmarks in place of the page, and back: beside History.
    private var bookmarksButton: some View {
        panelButton(.bookmarks, symbol: "book", title: L10n.webBookmarksTitle, id: "web-bookmarks-button")
    }

    /// History in place of the page, and back: in the Mac's toolbar, and in
    /// the tab strip on iPhone and iPad.
    private var historyButton: some View {
        panelButton(.history, symbol: "clock", title: L10n.webHistoryTitle, id: "web-history-button")
    }

    /// A button that shows `shown` in place of the page, or the page again;
    /// its symbol is filled while that is on show.
    private func panelButton(_ shown: BrowserPanel, symbol: String, title: String, id: String) -> some View {
        let on = panel == shown
        return Button { panel = on ? nil : shown } label: {
            Image(systemName: on ? symbol + ".fill" : symbol)
                #if os(iOS)
                .font(.app(.body).weight(.semibold))
                .frame(width: 44, height: 36)
                .contentShape(Rectangle())
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        #endif
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(title)
        .accessibilityIdentifier(id)
    }

    private var backButton: some View {
        Button { page.goBack() } label: { barIcon("chevron.backward") }
            .disabled(!page.canGoBack)
            .accessibilityLabel(L10n.webPageBack)
            .help(L10n.webPageBack)
            .accessibilityIdentifier("web-back")
    }

    private var forwardButton: some View {
        Button { page.goForward() } label: { barIcon("chevron.forward") }
            .disabled(!page.canGoForward)
            .accessibilityLabel(L10n.webPageForward)
            .help(L10n.webPageForward)
            .accessibilityIdentifier("web-forward")
    }

    /// Back's and Forward's symbol: a 44-point target beside the address on
    /// iPhone and iPad; the toolbar's own size on the Mac.
    private func barIcon(_ name: String) -> some View {
        Image(systemName: name)
            #if os(iOS)
            .font(.app(.body).weight(.semibold))
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
            #endif
    }

    /// Prints the page while it is on screen, then asks where to keep it,
    /// and says where it went. The browser stays.
    private func save() async {
        guard let library else { return }
        isSaving = true
        defer { isSaving = false }
        guard let pdf = await page.printedPages() else {
            saveFailed = true
            return
        }
        if let kept = await library.saveWebPage(pdf, name: page.documentName) { saved = kept }
    }
}

#if os(iOS)
/// Back and Forward beside the address: the accent, faded while there is
/// nowhere to go.
private struct BarButtonLook: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        content
            .buttonStyle(.plain)
            .foregroundStyle(enabled ? Theme.accent : Theme.secondaryText.opacity(0.5))
    }
}
#endif

/// The browser's own library model asks where to keep a page, asks for a
/// downloaded PDF's password, and says what went wrong, in the browser.
private struct BrowserLibraryPresentations: ViewModifier {
    let library: LibraryModel?

    func body(content: Content) -> some View {
        if let library {
            content.modifier(Presented(library: library))
        } else {
            content
        }
    }

    private struct Presented: ViewModifier {
        @Bindable var library: LibraryModel

        func body(content: Content) -> some View {
            content
                .sheet(item: $library.importLocationRequest, onDismiss: { library.finishImportLocation() }) { _ in
                    ImportLocationSheet(model: library)
                }
                // A locked PDF the page offered: asked here, where it was
                // downloaded (it was asked nowhere once the browser had a
                // model of its own).
                .modifier(PasswordPrompt(model: library))
                .alert(library.presentedError?.title ?? "",
                       isPresented: Binding(get: { library.presentedError != nil }, set: { if !$0 { library.presentedError = nil } }),
                       presenting: library.presentedError) { _ in
                    Button(L10n.ok, role: .cancel) {}
                } message: { error in
                    Text(error.message)
                }
        }
    }
}

/// What the browser can show in place of the page.
private enum BrowserPanel {
    case history, bookmarks
}

/// The window's tabs: each one's page title (or address), a close button,
/// and New Tab (⌘T) at the end. Scrolls sideways when there are many.
private struct BrowserTabStrip<Accessory: View>: View {
    let tabs: BrowserTabs
    /// Shown before New Tab.
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.xs) {
                        ForEach(Array(tabs.tabs.enumerated()), id: \.element.id) { index, tab in
                            chip(tab, index: index).id(tab.id)
                        }
                    }
                    .padding(.leading, Theme.Space.md)
                }
                .onChange(of: tabs.selectedID) { _, id in withAnimation { reader.scrollTo(id) } }
            }
            accessory
            Button { tabs.newTab() } label: {
                Image(systemName: "plus").font(.app(.body).weight(.semibold))
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .keyboardShortcut("t", modifiers: .command)
            .accessibilityLabel(L10n.webTabNew)
            .help(L10n.webTabNew)
            .accessibilityIdentifier("web-new-tab")
            .padding(.trailing, Theme.Space.sm)
        }
        .padding(.top, Theme.Space.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-tabs")
    }

    private func chip(_ tab: WebPageModel, index: Int) -> some View {
        let chosen = tab.id == tabs.selectedID
        let title = tab.title.flatMap { $0.isEmpty ? nil : $0 } ?? tab.url?.host() ?? L10n.webTabUntitled
        return HStack(spacing: 2) {
            Button { tabs.select(tab) } label: {
                Text(verbatim: title)
                    .font(.app(.footnote).weight(chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? Theme.primaryText : Theme.secondaryText)
                    .lineLimit(1)
                    .padding(.leading, Theme.Space.sm)
                    .frame(maxWidth: 180, minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(chosen ? L10n.selectionOn : L10n.selectionOff)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("web-tab-\(index)")
            Button { tabs.close(tab) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .frame(width: 28, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.secondaryText)
            .accessibilityLabel(L10n.webTabClose(title))
            .accessibilityIdentifier("web-tab-close-\(index)")
        }
        .background(chosen ? Theme.surface : Color.clear, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: chosen ? 0 : 0.5)
        }
    }
}

/// "Download “report.zip”?", before anything is kept.
private struct DownloadQuestionAlert: ViewModifier {
    let page: WebPageModel

    func body(content: Content) -> some View {
        content.alert(page.question.map { L10n.webDownloadAsk($0.name) } ?? "",
                      isPresented: Binding(get: { page.question != nil }, set: { if !$0 { page.answer(false) } }),
                      presenting: page.question) { _ in
            Button(L10n.webDownloadConfirm) { page.answer(true) }
                .accessibilityIdentifier("web-download-confirm")
            Button(L10n.cancel, role: .cancel) { page.answer(false) }
        } message: { _ in
            Text(L10n.webDownloadAskMessage)
        }
    }
}

/// The page itself: the tab on show's web view, in a holder that stays put
/// while tabs change and only swaps which web view it holds.
#if os(iOS)
private struct WebPageView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let holder = UIView()
        holder.backgroundColor = .clear
        hold(webView, in: holder)
        return holder
    }

    func updateUIView(_ holder: UIView, context: Context) {
        if webView.superview !== holder { hold(webView, in: holder) }
    }

    private func hold(_ webView: WKWebView, in holder: UIView) {
        for view in holder.subviews { view.removeFromSuperview() }
        webView.frame = holder.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(webView)
    }
}
#else
private struct WebPageView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let holder = NSView()
        hold(webView, in: holder)
        return holder
    }

    func updateNSView(_ holder: NSView, context: Context) {
        if webView.superview !== holder { hold(webView, in: holder) }
    }

    private func hold(_ webView: WKWebView, in holder: NSView) {
        for view in holder.subviews { view.removeFromSuperview() }
        webView.frame = holder.bounds
        webView.autoresizingMask = [.width, .height]
        holder.addSubview(webView)
    }
}
#endif
