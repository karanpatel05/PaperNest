import PaperNestCore
import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The web browser's window, with what opens it.
///
/// The owner, 2026-12-01: "Web browser should be build tab and history
/// separate window no pop up". On the Mac it is a window of its own, one
/// for the app (a second request brings it to the front). On iPhone and
/// iPad it fills the screen over the library (`PhotoImportPresentation`
/// says why not an iPad window).
public enum WebBrowserScene {
    public static let id = "browser"
    @MainActor public static var title: String { L10n.transferWebBrowser }

    /// The browser as a window of its own.
    @MainActor public static func window(session: LibrarySession) -> some View {
        WebBrowserView(session: session, isWindow: true)
            .environment(session)
    }
}

/// A web page opened privately and saved to the library as a PDF, its pages
/// laid out by the print system with the page's own print styles. Saving
/// asks where to keep the page, in this window, and the browser stays open,
/// saying where it went. Files a page offers are asked about, downloaded and
/// added to the library (into the folder on show when it was opened over
/// one), listed under the page.
struct WebBrowserView: View {
    let session: LibrarySession
    /// The library window it fills the screen over, on a phone: a saved file
    /// is opened there once the browser closes. Nil in a window of its own.
    var presenter: LibraryModel? = nil
    /// Where downloads go: the folder on show where it was opened over one;
    /// the library's top level in a window of its own.
    var downloadFolder: FolderID? = nil
    /// A window of its own (the Mac), rather than full screen over the
    /// library.
    let isWindow: Bool

    @Environment(\.dismiss) private var dismiss
    /// The library the browser keeps pages and files in: a model of its own,
    /// so the place to keep a page is asked in this window.
    @State private var library: LibraryModel?
    @State private var tabs = BrowserTabs()
    /// The tab on show.
    private var page: WebPageModel { tabs.selected }
    @State private var isSaving = false
    @State private var saveFailed = false
    /// History in place of the page.
    @State private var showsHistory = false
    /// The last page saved, until another page is opened.
    @State private var saved: LibraryModel.SavedWebPage?
    @FocusState private var addressFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                BrowserTabStrip(tabs: tabs) {
                    // Up here on iPhone and iPad: the keyboard, up on an
                    // empty tab, covers the bottom bar, and that is when a
                    // page from History is most wanted.
                    #if os(iOS)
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
                        // At its printed width: what is seen is what is saved.
                        .frame(width: WebPageModel.columnWidth)
                        #endif
                        .opacity(page.url == nil ? 0 : 1)
                        .accessibilityIdentifier("web-page")
                    if page.url == nil, page.failure == nil { start }
                    if let failure = page.failure { message(for: failure) }
                    if showsHistory {
                        BrowserHistoryView(history: .shared) { url in
                            page.address = url.absoluteString
                            page.go()
                            showsHistory = false
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if tabs.pages.contains(where: { !$0.downloads.isEmpty }) {
                    Divider()
                    WebDownloadTray(pages: tabs.pages, open: presenter.map { presenter in
                        { id in
                            presenter.pendingOpen = id
                            dismiss()
                        }
                    })
                }
            }
            .background(Theme.libraryBackground)
            .navigationTitle(page.title ?? WebBrowserScene.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .alert(L10n.webPageSaveFailed, isPresented: $saveFailed) {
                Button(L10n.ok, role: .cancel) {}
            }
            // A file asked about by any tab, the one on show or not.
            .modifier(DownloadQuestionAlert(page: tabs.pages.first { $0.question != nil } ?? page))
            .modifier(BrowserLibraryPresentations(library: library))
            .onChange(of: addressFocused) { _, focused in page.isEditingAddress = focused }
            .onChange(of: page.url) { _, _ in saved = nil }
            .onChange(of: tabs.selectedID) { _, _ in
                saved = nil
                showsHistory = false
                // An empty tab made with New Tab is for typing an address; a
                // tab a link opened is already loading.
                addressFocused = page.url == nil && !page.openedByPage
            }
            .task {
                await session.bootstrap()
                if library == nil {
                    let model = LibraryModel(session: session)
                    if let downloadFolder { model.sidebarSelection = .folder(downloadFolder) }
                    // The folders' names, for "Saved in “Clippings”".
                    await model.reloadSidebar()
                    library = model
                    tabs.library = model
                    tabs.history = .shared
                }
                addressFocused = page.url == nil
            }
        }
        // Every tab closes; downloads still arriving stop, files being added
        // carry on.
        .onDisappear { tabs.closeAll() }
        #if os(macOS)
        .frame(minWidth: WebPageModel.columnWidth + 80, idealWidth: WebPageModel.columnWidth + 140,
               minHeight: 560, idealHeight: 760)
        #endif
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

    private var addressBar: some View {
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

    /// Before any page: what to type, and that nothing is kept.
    private var start: some View {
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
        #if os(iOS)
        ToolbarItem(placement: .cancellationAction) {
            Button(L10n.done) { dismiss() }
                .accessibilityIdentifier("web-done")
        }
        #endif
        ToolbarItem(placement: .confirmationAction) {
            Button {
                Task { await save() }
            } label: {
                if isSaving { ProgressView() } else { Text(L10n.webPageSave) }
            }
            .disabled(!page.hasPage || page.isLoading || isSaving || page.failure != nil || library?.environment == nil)
            .accessibilityIdentifier("web-save")
        }
        #if os(iOS)
        ToolbarItemGroup(placement: .bottomBar) {
            backButton
            Spacer()
            forwardButton
        }
        #else
        ToolbarItemGroup(placement: .navigation) {
            backButton
            forwardButton
            historyButton
        }
        #endif
    }

    /// History in place of the page, and back: in the Mac's toolbar, and in
    /// the tab strip on iPhone and iPad.
    private var historyButton: some View {
        Button { showsHistory.toggle() } label: {
            Image(systemName: showsHistory ? "clock.fill" : "clock")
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
        .accessibilityLabel(L10n.webHistoryTitle)
        .accessibilityAddTraits(showsHistory ? .isSelected : [])
        .help(L10n.webHistoryTitle)
        .accessibilityIdentifier("web-history-button")
    }

    private var backButton: some View {
        Button { page.goBack() } label: { Image(systemName: "chevron.backward") }
            .disabled(!page.canGoBack)
            .accessibilityLabel(L10n.webPageBack)
            .help(L10n.webPageBack)
            .accessibilityIdentifier("web-back")
    }

    private var forwardButton: some View {
        Button { page.goForward() } label: { Image(systemName: "chevron.forward") }
            .disabled(!page.canGoForward)
            .accessibilityLabel(L10n.webPageForward)
            .help(L10n.webPageForward)
            .accessibilityIdentifier("web-forward")
    }

    /// Prints the page while it is on screen, then asks where to keep it,
    /// in this window, and says where it went. The browser stays open.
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

/// The browser's own library model asks where to keep a page, and says what
/// went wrong, in the browser's window.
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
