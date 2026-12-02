import Foundation
import Observation
import PaperTackCore
import PDFKit
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A web page opened to be saved as a PDF: the page, where it is going and
/// coming from, and its printed pages.
///
/// Pages open privately: the web view keeps nothing (no cookies, no site
/// data) once the window closes. Only web pages are opened or followed; a
/// link to anything else (mail, a phone number, an app) does nothing. A
/// link that asks for a new window opens a new tab (`BrowserTabs`), or in
/// this page where there are no tabs. A file to download is asked about
/// first, then added to the library (`WebDownloads.swift`).
@MainActor @Observable final class WebPageModel: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum Failure: Equatable {
        /// Plain http to a site on the internet: App Transport Security
        /// refuses it, so it is said plainly.
        case notSecure
        /// WebKit would not go there (a restricted port, say): it shows a
        /// blank page instead and calls that a success.
        case blocked
        /// The system's own words for what went wrong.
        case other(String)
    }

    /// Margins around the printed page, in points.
    static let margin: CGFloat = 36

    var address = ""
    private(set) var title: String?
    private(set) var url: URL?
    private(set) var progress: Double = 0
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// What went wrong with the last page asked for, until the next.
    private(set) var failure: Failure?
    /// A page has loaded with nothing wrong: it can be saved.
    private(set) var hasPage = false
    /// What was typed is not a web address.
    private(set) var refusedAddress = false

    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// The tab's identity in the strip.
    @ObservationIgnored let id = UUID()
    /// Opened by a page's link that asked for a new window, not by New Tab:
    /// it is about to load, so nothing is typed into its address.
    @ObservationIgnored var openedByPage = false
    /// Makes a tab for a page that asks for a new window, with WebKit's
    /// configuration, and gives back its web view; nil keeps it in this one.
    @ObservationIgnored var openInNewTab: ((WKWebViewConfiguration) -> WKWebView?)?

    // Downloads (`WebDownloads.swift`).
    /// This sheet's downloads, oldest first.
    var downloads: [WebDownload] = []
    /// A file the page offers, asked about before anything is kept.
    var question: DownloadQuestion?
    /// Where downloads go: the library, into the folder on show.
    @ObservationIgnored weak var library: LibraryModel?
    @ObservationIgnored var answerQuestion: ((Bool) -> Void)?
    @ObservationIgnored var rows: [ObjectIdentifier: WebDownload] = [:]
    /// The sheet has gone: nothing more is asked or started.
    @ObservationIgnored var isClosed = false

    /// `configuration`: WebKit's, for a page another asked to open in a new
    /// window. Otherwise a new one on `dataStore`, the tabs' shared private
    /// store, or a private store of its own.
    init(configuration given: WKWebViewConfiguration? = nil, dataStore: WKWebsiteDataStore? = nil) {
        let configuration = given ?? WKWebViewConfiguration()
        if given == nil { configuration.websiteDataStore = dataStore ?? .nonPersistent() }
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        #if os(macOS)
        // Shown at its printed width; taller than the sheet, it scrolls.
        webView.frame = CGRect(x: 0, y: 0, width: Self.columnWidth, height: 800)
        #endif
        observations = Self.observe(webView, for: self)
    }

    /// Opens what was typed, if it is a web address.
    func go() {
        guard let target = WebAddress.url(from: address) else {
            refusedAddress = true
            return
        }
        refusedAddress = false
        failure = nil
        address = target.absoluteString
        webView.load(URLRequest(url: target))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() {
        failure = nil
        webView.reload()
    }

    /// The name the saved document gets.
    var documentName: String {
        WebAddress.documentName(title: title, url: url) ?? L10n.webPageUntitled
    }

    /// Paper for the printed pages: Letter where measurements are American,
    /// A4 elsewhere.
    static var paper: CGSize {
        Locale.current.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    /// How wide the page is shown on the Mac: the width between the margins,
    /// in CSS pixels at print's 0.75 point a pixel, so what is seen is what
    /// is saved.
    static var columnWidth: CGFloat { (paper.width - 2 * margin) / 0.75 }

    /// The page printed to PDF pages, with the page's own print styles, or
    /// nil when it comes out as no pages. Images that load only when scrolled
    /// to are loaded first, so they are on the pages too.
    func printedPages() async -> Data? {
        await loadLazyImages()
        #if os(macOS)
        return await WebPagePrinter.pdf(of: webView, paper: Self.paper, margin: Self.margin, title: documentName)
        #else
        let paper = CGRect(origin: .zero, size: Self.paper)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.setValue(paper, forKey: "paperRect")
        renderer.setValue(paper.insetBy(dx: Self.margin, dy: Self.margin), forKey: "printableRect")
        guard renderer.numberOfPages > 0 else { return nil }
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, [kCGPDFContextTitle as String: documentName])
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for index in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: index, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        guard let document = PDFDocument(data: data as Data), document.pageCount > 0 else { return nil }
        return data as Data
        #endif
    }

    /// Images marked to load only when scrolled to are asked for now, and
    /// waited for (a few seconds at most), so the printed pages carry them.
    private func loadLazyImages() async {
        let script = """
        const images = Array.from(document.images);
        images.forEach(image => { image.loading = 'eager'; });
        await Promise.race([
            Promise.all(images.map(image => image.complete ? Promise.resolve()
                : new Promise(done => { image.addEventListener('load', done); image.addEventListener('error', done); }))),
            new Promise(done => setTimeout(done, 4000)),
        ]);
        return images.length;
        """
        _ = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient)
    }

    // MARK: Following the page

    /// Watches the page's title, address, progress and history. Each
    /// handler is `@Sendable`, so it carries no claim to the main actor
    /// wherever WebKit calls it from; it only hands the news there.
    private static func observe(_ webView: WKWebView, for owner: WebPageModel) -> [NSKeyValueObservation] {
        func watch<Value>(_ path: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            webView.observe(path, options: [.initial, .new]) { @Sendable [weak owner] _, _ in
                Task { @MainActor in owner?.refresh() }
            }
        }
        return [watch(\.title), watch(\.url), watch(\.estimatedProgress), watch(\.isLoading),
                watch(\.canGoBack), watch(\.canGoForward)]
    }

    private func refresh() {
        title = webView.title.flatMap { $0.isEmpty ? nil : $0 }
        url = webView.url
        progress = webView.estimatedProgress
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        // The field follows the page, except while something is being typed;
        // never to a blank page WebKit put in place of one it refused.
        if let url, WebAddress.isWebPage(url), !isEditingAddress { address = url.absoluteString }
        // A title that comes after the page has loaded: the page recorded,
        // until another commits (`url` moves as soon as one is asked for).
        if let recordedURL { history?.retitle(recordedURL, title: title) }
    }

    /// Where loaded pages are recorded (`BrowserHistory`); nil records none.
    @ObservationIgnored var history: BrowserHistory?
    /// The page last recorded, while it is still the one on show.
    @ObservationIgnored private var recordedURL: URL?

    /// Set by the sheet while its address field has focus.
    @ObservationIgnored var isEditingAddress = false

    // WebKit calls these on the main actor.

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
        if navigationAction.shouldPerformDownload {
            // `<a download>`, including a file the page made itself.
            decisionHandler(WebAddress.mayDownload(url) ? .download : .cancel)
        } else {
            decisionHandler(WebAddress.isWebPage(url) ? .allow : .cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")
        let isFile = !navigationResponse.canShowMIMEType || WebAddress.isAttachment(disposition)
        decisionHandler(isFile && navigationResponse.isForMainFrame ? .download : .allow)
    }

    /// The page on show stays savable until another replaces it: a link
    /// may turn into a download and leave it where it was.
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // Another page is on show now: a title from here on is not the last one's.
        recordedURL = nil
        hasPage = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refresh()
        // A refused address finishes as `about:blank`: not a page to save.
        guard let url = webView.url, WebAddress.isWebPage(url) else {
            hasPage = false
            failure = .blocked
            return
        }
        hasPage = true
        history?.record(url, title: title)
        recordedURL = url
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        hasPage = false
        fail(Self.failure(for: error))
    }

    /// Nothing replaced the page on show; what was asked for says why.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        fail(Self.failure(for: error))
    }

    /// A link that asks for a new window opens a new tab, which WebKit then
    /// loads; with no tabs, in this one. Only web pages.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url, WebAddress.isWebPage(url) else { return nil }
        if let openInNewTab, let tab = openInNewTab(configuration) { return tab }
        webView.load(navigationAction.request)
        return nil
    }

    private func fail(_ failure: Failure?) {
        refresh()
        // Stopping a load, or the cancelled download, is not a failure to say.
        if let failure, self.failure == nil { self.failure = failure }
    }

    /// What to say for `error`; nil for a load that was only stopped.
    private static func failure(for error: any Error) -> Failure? {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return nil }
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
            return .notSecure
        }
        // WebKit's "frame load interrupted": a link that became a download.
        if error.domain == "WebKitErrorDomain", error.code == 102 { return nil }
        return .other(error.localizedDescription)
    }
}
