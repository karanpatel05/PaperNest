import Foundation
import Observation
import PaperTackCore

/// The web pages visited in the browser, newest first (owner, 2026-12-01:
/// "Web browser should be build tab and history").
///
/// **Device state, not library data.** A small JSON file in this device's
/// Application Support, next to the library rather than in it: not in the
/// library's database, not synced through iCloud, and not in PaperTack's
/// backups (a backup of the whole device may still carry it). Clear History
/// deletes the file. Pages still open privately otherwise: no cookies or
/// site data are kept.
///
/// A page is recorded once it has loaded, from any tab: web pages only, and
/// never a failed load. Visiting again the page at the top of the list moves
/// nothing and updates its title and time; at most `limit` visits are kept.
@MainActor @Observable final class BrowserHistory {
    struct Visit: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        let url: URL
        var title: String
        var date: Date
    }

    static let limit = 1000

    private(set) var visits: [Visit] = []
    @ObservationIgnored let location: URL
    @ObservationIgnored private let now: () -> Date
    /// Writes go one after another, off the main thread.
    @ObservationIgnored private var writing: Task<Void, Never>?

    /// The app's own: Application Support, except in a DEBUG run on a
    /// throwaway library (`-PaperTackLibraryPath`), where it sits beside that
    /// library, and under tests, in a temporary folder, so neither ever
    /// touches a real history.
    static let shared = BrowserHistory(location: defaultLocation())

    static func defaultLocation() -> URL {
        BrowserStorage.defaultLocation(file: "BrowserHistory.json", testFile: "PaperTackTestHistory")
    }

    /// Under tests, a temporary file; beside a throwaway library when one was
    /// named (DEBUG runs); otherwise in Application Support.
    static func location(underTests: Bool, libraryPath: String?, support: URL) -> URL {
        BrowserStorage.location(file: "BrowserHistory.json", testFile: "PaperTackTestHistory",
                                underTests: underTests, libraryPath: libraryPath, support: support)
    }

    init(location: URL, now: @escaping () -> Date = Date.init) {
        self.location = location
        self.now = now
        if let data = try? Data(contentsOf: location),
           let saved = try? JSONDecoder().decode([Visit].self, from: data) {
            visits = Array(saved.prefix(Self.limit))
        }
    }

    /// A page has loaded. Only web pages; a title may be empty.
    func record(_ url: URL, title: String?) {
        guard WebAddress.isWebPage(url) else { return }
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if var top = visits.first, top.url == url {
            top.date = now()
            if !title.isEmpty { top.title = title }
            visits[0] = top
        } else {
            visits.insert(Visit(url: url, title: title, date: now()), at: 0)
            if visits.count > Self.limit { visits.removeLast(visits.count - Self.limit) }
        }
        save()
    }

    /// A page got its title after it was recorded (a title can come after
    /// the page has loaded, or change): its newest visit takes it.
    func retitle(_ url: URL, title: String?) {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              let index = visits.firstIndex(where: { $0.url == url }), visits[index].title != title else { return }
        visits[index].title = title
        save()
    }

    func remove(_ visit: Visit) {
        visits.removeAll { $0.id == visit.id }
        save()
    }

    /// Everything goes, and the file with it.
    func clear() {
        visits = []
        let location = location
        let previous = writing
        writing = Task.detached(priority: .utility) {
            await previous?.value
            try? FileManager.default.removeItem(at: location)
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

    /// Waits for the writes asked for so far; tests use it.
    func settle() async { await writing?.value }

    private func save() {
        let snapshot = visits
        let location = location
        let previous = writing
        writing = Task.detached(priority: .utility) {
            await previous?.value
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: location, options: .atomic)
        }
    }
}

/// Where the browser keeps what it keeps on this device (History,
/// bookmarks): a file each, in Application Support next to the library
/// folder; beside the library in a DEBUG run on a throwaway one
/// (`-PaperTackLibraryPath`); a temporary file under tests. Never a real one
/// from a test or a throwaway run.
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

    private var days: [(day: Date, visits: [BrowserHistory.Visit])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: history.visits) { calendar.startOfDay(for: $0.date) }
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

    private func row(_ visit: BrowserHistory.Visit) -> some View {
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
