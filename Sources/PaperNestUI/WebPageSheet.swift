import PaperNestCore
import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Import → Web Page…: a web page opened privately and saved to the library
/// as a PDF, its pages laid out by the print system with the page's own print
/// styles. The pages are made while the page is on screen; the sheet then
/// closes, and the library asks where to keep them once it has gone (two
/// sheets cannot be asked for at once). Files the page offers are asked about,
/// downloaded, and added to the folder on show, listed under the page.
struct WebPageSheet: View {
    @Bindable var library: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var page = WebPageModel()
    @State private var isSaving = false
    @State private var saveFailed = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                addressBar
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
                    WebDownloadTray(page: page) { id in
                        library.pendingOpen = id
                        dismiss()
                    }
                }
            }
            .background(Theme.libraryBackground)
            .navigationTitle(page.title ?? L10n.webPageTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .alert(L10n.webPageSaveFailed, isPresented: $saveFailed) {
                Button(L10n.ok, role: .cancel) {}
            }
            .modifier(DownloadQuestionAlert(page: page))
            .onChange(of: addressFocused) { _, focused in page.isEditingAddress = focused }
            .task {
                page.library = library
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
        ToolbarItem(placement: .cancellationAction) {
            Button(L10n.cancel) { dismiss() }
                .accessibilityIdentifier("web-cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
            Button {
                Task { await save() }
            } label: {
                if isSaving { ProgressView() } else { Text(L10n.webPageSave) }
            }
            .disabled(!page.hasPage || page.isLoading || isSaving || page.failure != nil)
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

    /// Prints the page while it is on screen, then closes; the library takes
    /// the pages once the sheet has gone (`LibraryModel.finishWebPage`).
    private func save() async {
        isSaving = true
        defer { isSaving = false }
        guard let pdf = await page.printedPages() else {
            saveFailed = true
            return
        }
        library.pendingWebPage = LibraryModel.PendingWebPage(pdf: pdf, name: page.documentName)
        dismiss()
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
