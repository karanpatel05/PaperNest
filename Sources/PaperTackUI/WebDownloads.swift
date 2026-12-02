import Foundation
import Observation
import PaperTackCore
import SwiftUI
import WebKit

/// A file the page offers: asked about by name before anything is kept.
struct DownloadQuestion: Identifiable {
    let id = UUID()
    let name: String
}

/// One file downloaded in the web page sheet, from asking to kept.
///
/// It goes to a folder of its own in the temporary directory (so two files
/// of one name cannot meet), then the library adds it into the folder that
/// was on show, and the temporary copy goes.
@MainActor @Observable final class WebDownload: Identifiable {
    enum State: Equatable {
        case downloading
        case adding
        case saved(ItemID)
        /// A locked PDF: the library asks for its password once the sheet
        /// has gone.
        case needsPassword
        case failed
        case notAdded
        case cancelled
    }

    let id = UUID()
    let name: String
    /// Where it goes; nil for the library's top level.
    let folder: FolderID?
    /// The folder's name, to say where it went; nil for the top level.
    let place: String?
    private(set) var received: Int64 = 0
    /// Its size, when the server said.
    private(set) var expected: Int64?
    var state: State = .downloading

    @ObservationIgnored let directory: URL
    @ObservationIgnored var download: WKDownload?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    var fileURL: URL { directory.appendingPathComponent(name) }

    init(name: String, folder: FolderID?, place: String?, expected: Int64) {
        self.name = name
        self.folder = folder
        self.place = place
        self.expected = expected > 0 ? expected : nil
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperTackDownload-\(UUID().uuidString)", isDirectory: true)
    }

    /// Follows the bytes as they arrive. The handler is `@Sendable`: it
    /// carries no claim to the main actor wherever it is called, and only
    /// hands the numbers there.
    func follow(_ progress: Progress) {
        observation = progress.observe(\.completedUnitCount, options: [.initial, .new]) { @Sendable [weak self] progress, _ in
            let (done, total) = (progress.completedUnitCount, progress.totalUnitCount)
            Task { @MainActor in self?.update(received: done, expected: total) }
        }
    }

    private func update(received: Int64, expected: Int64) {
        self.received = max(received, 0)
        if expected > 0 { self.expected = expected }
    }

    func stopFollowing() {
        observation = nil
        download = nil
    }

    func removeTemporaryCopy() {
        try? FileManager.default.removeItem(at: directory)
    }
}

extension WebPageModel: WKDownloadDelegate {
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    /// Asks first. While one question is showing, any other file the page
    /// offers is turned down at once, so a page cannot pile them up.
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor (URL?) -> Void) {
        guard question == nil, !isClosed else { return completionHandler(nil) }
        let name = WebAddress.downloadFilename(suggestedFilename) ?? L10n.webDownloadUntitled
        let expected = response.expectedContentLength
        question = DownloadQuestion(name: name)
        answerQuestion = { [weak self] keep in
            guard let self else { return completionHandler(nil) }
            self.question = nil
            self.answerQuestion = nil
            guard keep, !self.isClosed,
                  let row = self.start(download, named: name, expected: expected) else { return completionHandler(nil) }
            completionHandler(row.fileURL)
        }
    }

    /// The person's answer to `question`.
    func answer(_ keep: Bool) {
        answerQuestion?(keep)
    }

    private func start(_ download: WKDownload, named name: String, expected: Int64) -> WebDownload? {
        let row = WebDownload(name: name, folder: library?.currentFolderID, place: library?.currentFolderName,
                              expected: expected)
        do {
            try FileManager.default.createDirectory(at: row.directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        row.download = download
        row.follow(download.progress)
        rows[ObjectIdentifier(download)] = row
        downloads.append(row)
        return row
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let row = rows.removeValue(forKey: ObjectIdentifier(download)) else { return }
        row.stopFollowing()
        guard row.state == .downloading, let library else {
            row.removeTemporaryCopy()
            if row.state == .downloading { row.state = .notAdded }
            return
        }
        row.state = .adding
        // Not tied to the sheet: closing it does not stop a file being added.
        Task {
            switch await library.importDownload(row.fileURL, into: row.folder) {
            case .saved(let id): row.state = .saved(id)
            case .needsPassword: row.state = .needsPassword
            case .notAdded: row.state = .notAdded
            }
            // The library has the file now (a locked PDF's bytes are held by
            // the password prompt), so the temporary copy can go.
            row.removeTemporaryCopy()
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard let row = rows.removeValue(forKey: ObjectIdentifier(download)) else { return }
        row.stopFollowing()
        if row.state != .cancelled { row.state = .failed }
        row.removeTemporaryCopy()
    }

    /// Stops a download still arriving; what arrived is not kept.
    func cancel(_ row: WebDownload) {
        guard row.state == .downloading, let download = row.download else { return }
        row.state = .cancelled
        rows.removeValue(forKey: ObjectIdentifier(download))
        row.stopFollowing()
        download.cancel { _ in row.removeTemporaryCopy() }
    }

    /// The window is going: an open question is answered no, downloads still
    /// arriving stop and their partial files go. Files already handed to the
    /// library are left to finish being added.
    func close() {
        isClosed = true
        answer(false)
        for row in downloads where row.state == .downloading { cancel(row) }
        webView.stopLoading()
    }

    /// A file it asked for is still arriving or being added.
    var isBringingFilesIn: Bool {
        downloads.contains { $0.state == .downloading || $0.state == .adding }
    }

    /// Its tab is closed while a file still arrives: the page stops and asks
    /// nothing more, and the downloads carry on.
    func retire() {
        answer(false)
        webView.stopLoading()
    }
}

/// The sheet's downloads, under the page: each one's name and how it is
/// going, Cancel while it arrives, and Open once it is in the library.
struct WebDownloadTray: View {
    /// The window's pages: its tabs, then closed ones still bringing a file in.
    let pages: [WebPageModel]
    /// Opens a saved file in the library the browser was shown over; nil in
    /// a window of its own, which has no library to show it in.
    let open: ((ItemID) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(L10n.webPageDownload)
                .font(.app(.footnote).weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: Theme.Space.xs) {
                    ForEach(Array(rows.enumerated()), id: \.element.row.id) { index, entry in
                        line(entry.row, of: entry.page, index: index)
                    }
                }
            }
            .frame(maxHeight: 180)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Space.md)
        .background(Theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-downloads")
    }

    /// Every page's downloads, in the order of the pages.
    private var rows: [(page: WebPageModel, row: WebDownload)] {
        pages.flatMap { page in page.downloads.map { (page, $0) } }
    }

    private func line(_ row: WebDownload, of page: WebPageModel, index: Int) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Image(systemName: icon(row.state))
                .font(.system(size: 20))
                .foregroundStyle(row.state == .failed || row.state == .notAdded ? Theme.danger : Theme.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.name)
                    .font(.app(.subheadline).weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if row.state == .downloading, let expected = row.expected {
                    ProgressView(value: Double(row.received), total: Double(max(expected, 1)))
                        .tint(Theme.accent)
                        .accessibilityHidden(true)
                }
                Text(status(row))
                    .font(.app(.caption))
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityIdentifier("web-download-status-\(index)")
            }
            Spacer(minLength: 0)
            switch row.state {
            case .downloading:
                Button { page.cancel(row) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 22))
                }
                .foregroundStyle(Theme.secondaryText)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(L10n.webDownloadCancel)
                .accessibilityIdentifier("web-download-cancel-\(index)")
            case .saved(let id) where open != nil:
                Button(L10n.webDownloadOpen) { open?(id) }
                    .font(.app(.subheadline).weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("web-download-open-\(index)")
            default:
                EmptyView()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-download-\(index)")
    }

    private func icon(_ state: WebDownload.State) -> String {
        switch state {
        case .downloading, .adding: "arrow.down.circle"
        case .saved: "checkmark.circle.fill"
        case .needsPassword: "lock.circle"
        case .failed, .notAdded: "exclamationmark.circle"
        case .cancelled: "xmark.circle"
        }
    }

    private func status(_ row: WebDownload) -> String {
        switch row.state {
        case .downloading:
            let received = ByteCountFormatter.string(fromByteCount: row.received, countStyle: .file)
            guard let expected = row.expected else { return received }
            return L10n.webDownloadProgress(received, ByteCountFormatter.string(fromByteCount: expected, countStyle: .file))
        case .adding: return L10n.webDownloadAdding
        case .saved: return row.place.map(L10n.webDownloadSavedIn) ?? L10n.webDownloadSavedLibrary
        case .needsPassword: return L10n.webDownloadPassword
        case .failed: return L10n.webDownloadFailed
        case .notAdded: return L10n.webDownloadNotAdded
        case .cancelled: return L10n.webDownloadCancelled
        }
    }
}
