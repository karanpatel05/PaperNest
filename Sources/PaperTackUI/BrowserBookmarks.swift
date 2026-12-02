import Foundation
import Observation
import PaperTackCore

/// The web pages kept with the star in the browser's address, newest first
/// (owner, 2026-12-02: "Yes, bookmarks").
///
/// **Device state, like History** (`BrowserHistory`): a small JSON file of
/// its own next to the library folder (`BrowserStorage`), not in the
/// library's database, not synced and not in PaperTack's backups. Clear
/// History leaves it alone.
///
/// One bookmark per address; web pages only. A new one is named after the
/// page's title, or its host when it has none, and can be renamed.
@MainActor @Observable final class BrowserBookmarks {
    struct Bookmark: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        let url: URL
        var title: String
        let added: Date
    }

    private(set) var bookmarks: [Bookmark] = []
    @ObservationIgnored let location: URL
    @ObservationIgnored private let now: () -> Date
    /// Writes go one after another, off the main thread.
    @ObservationIgnored private var writing: Task<Void, Never>?

    /// The app's own; never a real one from a test or a throwaway library.
    static let shared = BrowserBookmarks(location: defaultLocation())

    static func defaultLocation() -> URL {
        BrowserStorage.defaultLocation(file: "BrowserBookmarks.json", testFile: "PaperTackTestBookmarks")
    }

    static func location(underTests: Bool, libraryPath: String?, support: URL) -> URL {
        BrowserStorage.location(file: "BrowserBookmarks.json", testFile: "PaperTackTestBookmarks",
                                underTests: underTests, libraryPath: libraryPath, support: support)
    }

    init(location: URL, now: @escaping () -> Date = Date.init) {
        self.location = location
        self.now = now
        if let data = try? Data(contentsOf: location),
           let saved = try? JSONDecoder().decode([Bookmark].self, from: data) {
            bookmarks = saved
        }
    }

    /// Whether this page is kept: the star is filled.
    func contains(_ url: URL?) -> Bool {
        guard let url else { return false }
        return bookmarks.contains { $0.url == url }
    }

    /// Keeps a page, at the top. Nothing happens for one already kept, or
    /// for anything but a web page.
    func add(_ url: URL, title: String?) {
        guard WebAddress.isWebPage(url), !contains(url) else { return }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = trimmed.isEmpty ? (url.host() ?? url.absoluteString) : trimmed
        bookmarks.insert(Bookmark(url: url, title: name, added: now()), at: 0)
        save()
    }

    /// The star: keeps the page, or lets it go if it is kept. True when it
    /// is kept afterwards.
    @discardableResult
    func toggle(_ url: URL, title: String?) -> Bool {
        if let kept = bookmarks.first(where: { $0.url == url }) {
            remove(kept)
            return false
        }
        add(url, title: title)
        return contains(url)
    }

    /// A new name; an empty one changes nothing.
    func rename(_ bookmark: Bookmark, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = bookmarks.firstIndex(where: { $0.id == bookmark.id }),
              bookmarks[index].title != name else { return }
        bookmarks[index].title = name
        save()
    }

    func remove(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        save()
    }

    /// Waits for the writes asked for so far; tests use it.
    func settle() async { await writing?.value }

    private func save() {
        let snapshot = bookmarks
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

#if canImport(SwiftUI)
import SwiftUI

/// Bookmarks in the browser, in place of the page, as History is: newest
/// first. A tap opens one in the tab on show; each can be renamed or
/// removed (a swipe on iPhone and iPad, the context menu everywhere).
struct BrowserBookmarksView: View {
    let bookmarks: BrowserBookmarks
    let open: (URL) -> Void
    @State private var renaming: BrowserBookmarks.Bookmark?
    @State private var name = ""

    var body: some View {
        Group {
            if bookmarks.bookmarks.isEmpty {
                AppEmptyState(title: L10n.webBookmarksTitle, systemImage: "book", description: L10n.webBookmarksEmpty)
                    .accessibilityIdentifier("web-bookmarks-empty")
            } else {
                List {
                    ForEach(Array(bookmarks.bookmarks.enumerated()), id: \.element.id) { index, bookmark in
                        row(bookmark, index: index)
                    }
                }
            }
        }
        .background(Theme.libraryBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("web-bookmarks")
        .alert(L10n.webBookmarksRenameTitle, isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { bookmark in
            TextField(L10n.renamePlaceholder, text: $name)
                .accessibilityIdentifier("web-bookmark-name")
            Button(L10n.cancel, role: .cancel) {}
            Button(L10n.ok) { bookmarks.rename(bookmark, to: name) }
                .accessibilityIdentifier("web-bookmark-rename-save")
        }
    }

    private func row(_ bookmark: BrowserBookmarks.Bookmark, index: Int) -> some View {
        Button { open(bookmark.url) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: bookmark.title)
                    .font(.app(.body))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text(verbatim: BrowserHistory.shownAddress(bookmark.url))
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
            Button(L10n.rename) { startRenaming(bookmark) }
            Button(L10n.webBookmarksRemove, role: .destructive) { bookmarks.remove(bookmark) }
        }
        #if os(iOS)
        .swipeActions {
            Button(L10n.webBookmarksRemove, role: .destructive) { bookmarks.remove(bookmark) }
            Button(L10n.rename) { startRenaming(bookmark) }
        }
        #endif
        .accessibilityIdentifier("web-bookmark-\(index)")
    }

    private func startRenaming(_ bookmark: BrowserBookmarks.Bookmark) {
        name = bookmark.title
        renaming = bookmark
    }
}
#endif
