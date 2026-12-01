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
    @State private var page = WebPageModel()
    @State private var isSaving = false
    @State private var saveFailed = false
    /// The last page saved, until another page is opened.
    @State private var saved: LibraryModel.SavedWebPage?
    @FocusState private var addressFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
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
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !page.downloads.isEmpty {
                    Divider()
                    WebDownloadTray(page: page, open: presenter.map { presenter in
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
            .modifier(DownloadQuestionAlert(page: page))
            .modifier(BrowserLibraryPresentations(library: library))
            .onChange(of: addressFocused) { _, focused in page.isEditingAddress = focused }
            .onChange(of: page.url) { _, _ in saved = nil }
            .task {
                await session.bootstrap()
                if library == nil {
                    let model = LibraryModel(session: session)
                    if let downloadFolder { model.sidebarSelection = .folder(downloadFolder) }
                    // The folders' names, for "Saved in “Clippings”".
                    await model.reloadSidebar()
                    library = model
                    page.library = model
                }
                addressFocused = page.url == nil
            }
        }
        // Downloads still arriving stop; files being added carry on.
        .onDisappear { page.close() }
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
            TextField(L10n.webPageAddress, text: $page.address)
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
        }
        #endif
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

/// The page itself.
#if os(iOS)
private struct WebPageView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
private struct WebPageView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
