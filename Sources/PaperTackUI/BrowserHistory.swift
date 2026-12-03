import Foundation
import Observation
import PaperTackCore
import PaperTackStore

/// The web pages visited in the browser, newest first (owner, 2026-12-01:
/// "Web browser should be build tab and history").
///
/// **Library data, synced** (owner, 2026-12-02: "Sync them through
/// iCloud"): each visit is a row of the library (`LibraryStore.webVisits`)
/// and, with iCloud Sync on, a record on every device; Clear History clears
/// them all. Pages still open privately otherwise: no cookies or site data
/// are kept.
///
/// A page is recorded once it has loaded, from any tab: web pages only, and
/// never a failed load. The page at the top loading again moves its visit
/// rather than listing it twice; at most `BrowserStore.visitLimit` are kept.
/// Changes go to the library one after another, and the list follows once
/// each is saved.
@MainActor @Observable final class BrowserHistory {
    private(set) var visits: [WebVisit] = []
    @ObservationIgnored private(set) var session: LibrarySession?
    /// Changes go one after another.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var importedFile = false

    /// The app's own, for every window: there is one library per app.
    static let shared = BrowserHistory()

    init(session: LibrarySession? = nil) {
        self.session = session
    }

    /// The library to keep History in. The first time, a History file left
    /// by a build from before it synced is taken in, then removed.
    func attach(_ session: LibrarySession, legacyFile: URL = BrowserLegacyFiles.historyLocation()) async {
        self.session = session
        if !importedFile {
            importedFile = true
            enqueue { store in try await BrowserLegacyFiles.importHistory(from: legacyFile, into: store) }
        }
        await settle()
        await reload()
    }

    /// As the library has it now: after another device's visits arrive.
    func reload() async {
        guard let store = session?.environment?.store, let saved = try? await store.webVisits() else { return }
        if saved != visits { visits = saved }
    }

    /// A page has loaded. Only web pages; a title may be empty.
    func record(_ url: URL, title: String?) {
        enqueue { try await $0.recordWebVisit(url, title: title) }
    }

    /// A page got its title after it was recorded: its newest visit takes it.
    func retitle(_ url: URL, title: String?) {
        enqueue { try await $0.retitleWebVisit(url, title: title) }
    }

    func remove(_ visit: WebVisit) {
        enqueue { try await $0.removeWebVisit(visit.id) }
    }

    /// Every visit, here and on the other devices.
    func clear() {
        enqueue { try await $0.clearWebVisits() }
    }

    /// Waits for the changes asked for so far, and the list to follow.
    func settle() async { await work?.value }

    private func enqueue(_ change: @escaping @Sendable (LibraryStore) async throws -> Void) {
        let previous = work
        work = Task { [weak self] in
            await previous?.value
            guard let self, let store = self.session?.environment?.store else { return }
            try? await change(store)
            await self.reload()
        }
    }

    /// A page's address as History shows it: escapes decoded, so a French or
    /// Spanish page shows its accents, unless decoding would show characters
    /// that can disguise an address (direction marks, invisible characters,
    /// line breaks); then it is shown escaped, as it is.
    nonisolated static func shownAddress(_ url: URL) -> String {
        let address = url.absoluteString
        guard let decoded = address.removingPercentEncoding, decoded != address else { return address }
        let disguising = decoded.unicodeScalars.contains { scalar in
            let category = scalar.properties.generalCategory
            return category == .format || category == .control
                || (scalar.properties.isWhitespace && scalar != " ")
        }
        return disguising ? address : decoded
    }
}

/// The files History and the bookmarks were kept in before they synced
/// (2026-12-01 and 02): JSON beside the library folder; beside the library
/// in a DEBUG run on a throwaway one (`-PaperTackLibraryPath`); a temporary
/// file under tests. Each is taken into the library once, then removed, only
/// after the library has saved what it held.
enum BrowserLegacyFiles {
    private struct Visit: Decodable {
        let url: URL
        let title: String
        let date: Date
    }

    private struct Bookmark: Decodable {
        let url: URL
        let title: String
        let added: Date
    }

    static func historyLocation() -> URL {
        BrowserStorage.defaultLocation(file: "BrowserHistory.json", testFile: "PaperTackTestHistory")
    }

    static func bookmarksLocation() -> URL {
        BrowserStorage.defaultLocation(file: "BrowserBookmarks.json", testFile: "PaperTackTestBookmarks")
    }

    static func importHistory(from file: URL, into store: LibraryStore) async throws {
        guard let data = try? Data(contentsOf: file) else { return }
        if let visits = try? JSONDecoder().decode([Visit].self, from: data) {
            try await store.importWebVisits(visits.map { (url: $0.url, title: $0.title, visitedAt: $0.date) })
        }
        try? FileManager.default.removeItem(at: file)
    }

    static func importBookmarks(from file: URL, into store: LibraryStore) async throws {
        guard let data = try? Data(contentsOf: file) else { return }
        if let bookmarks = try? JSONDecoder().decode([Bookmark].self, from: data) {
            try await store.importWebBookmarks(bookmarks.map { (url: $0.url, title: $0.title, createdAt: $0.added) })
        }
        try? FileManager.default.removeItem(at: file)
    }
}

/// Where those files were: in Application Support next to the library
/// folder; beside the library in a DEBUG run on a throwaway one; a temporary
/// file under tests.
enum BrowserStorage {
    static func defaultLocation(file: String, testFile: String) -> URL {
        let environment = ProcessInfo.processInfo.environment
        let underTests = environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        var libraryPath: String?
        #if DEBUG
        libraryPath = UserDefaults.standard.string(forKey: "PaperTackLibraryPath")
        #endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return location(file: file, testFile: testFile, underTests: underTests, libraryPath: libraryPath, support: support)
    }

    static func location(file: String, testFile: String, underTests: Bool, libraryPath: String?, support: URL) -> URL {
        if underTests {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("\(testFile)-\(ProcessInfo.processInfo.processIdentifier).json")
        }
        if let libraryPath, !libraryPath.isEmpty {
            return URL(fileURLWithPath: libraryPath).deletingLastPathComponent().appendingPathComponent(file)
        }
        return support.appendingPathComponent(Brand.storageDirectoryName, isDirectory: true).appendingPathComponent(file)
    }
}

#if canImport(SwiftUI)
import SwiftUI

/// History in the browser's window, in place of the page (not a pop-up):
/// the pages visited by day, newest first. A tap opens one in the tab on
/// show; each can be removed, and Clear History removes them all, asked
/// first.
struct BrowserHistoryView: View {
    let history: BrowserHistory
    let open: (URL) -> Void
    @State private var askingToClear = false

    private var days: [(day: Date, visits: [WebVisit])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: history.visits) { calendar.startOfDay(for: $0.visitedAt) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        Group {
            if history.visits.isEmpty {
                AppEmptyState(title: L10n.webHistoryTitle, systemImage: "clock", description: L10n.webHistoryEmpty)
                    .accessibilityIdentifier("web-history-empty")
            } else {
                List {
                    Section {
                        Button(L10n.webHistoryClear, role: .destructive) { askingToClear = true }
                            .accessibilityIdentifier("web-history-clear")
                    }
                    ForEach(Array(days.enumerated()), id: \.element.day) { _, day in
                        Section(Self.heading(day.day)) {
                            ForEach(day.visits) { visit in
                                row(visit)
                            }
                            .onDelete { offsets in
                                for index in offsets { history.remove(day.visits[index]) }
                            }
                        }
                    }
                }
            }
        }
        .background(Theme.libraryBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-history")
        .confirmationDialog(L10n.webHistoryClearAsk, isPresented: $askingToClear, titleVisibility: .visible) {
            Button(L10n.webHistoryClear, role: .destructive) { history.clear() }
                .accessibilityIdentifier("web-history-clear-confirm")
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.webHistoryClearMessage)
        }
    }

    private func row(_ visit: WebVisit) -> some View {
        let index = history.visits.firstIndex { $0.id == visit.id } ?? 0
        return Button { open(visit.url) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: visit.title.isEmpty ? (visit.url.host() ?? visit.url.absoluteString) : visit.title)
                    .font(.app(.body))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text(verbatim: BrowserHistory.shownAddress(visit.url))
                    .font(.app(.caption))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.webHistoryRemove, role: .destructive) { history.remove(visit) }
        }
        .accessibilityIdentifier("web-history-\(index)")
    }

    private static func heading(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return L10n.webHistoryToday }
        if calendar.isDateInYesterday(day) { return L10n.webHistoryYesterday }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }
}
#endif
