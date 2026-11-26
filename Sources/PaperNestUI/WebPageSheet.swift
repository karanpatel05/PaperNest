#if os(iOS)
import PaperNestCore
import SwiftUI
import UIKit
import WebKit

/// Import → Web Page…: a web page opened privately and saved to the library
/// as a PDF, its pages laid out by the print system with the page's own print
/// styles. The pages are made while the page is on screen; the sheet then
/// closes, and the library asks where to keep them once it has gone (two
/// sheets cannot be asked for at once).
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
                        .opacity(page.url == nil ? 0 : 1)
                        .accessibilityIdentifier("web-page")
                    if page.url == nil, page.failure == nil { start }
                    if let failure = page.failure { message(for: failure) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.libraryBackground)
            .navigationTitle(page.title ?? L10n.webPageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .alert(L10n.webPageSaveFailed, isPresented: $saveFailed) {
                Button(L10n.ok, role: .cancel) {}
            }
            .onChange(of: addressFocused) { _, focused in page.isEditingAddress = focused }
            .task { addressFocused = page.url == nil }
        }
    }

    private var addressBar: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: page.url?.scheme == "https" ? "lock.fill" : "globe")
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            TextField(L10n.webPageAddress, text: $page.address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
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
        case .download: L10n.webPageDownload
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
            .disabled(!page.hasPage || page.isLoading || isSaving)
            .accessibilityIdentifier("web-save")
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button { page.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!page.canGoBack)
                .accessibilityLabel(L10n.webPageBack)
                .accessibilityIdentifier("web-back")
            Spacer()
            Button { page.goForward() } label: { Image(systemName: "chevron.forward") }
                .disabled(!page.canGoForward)
                .accessibilityLabel(L10n.webPageForward)
                .accessibilityIdentifier("web-forward")
        }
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

/// The page itself.
private struct WebPageView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
