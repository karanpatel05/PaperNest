import Foundation
import Observation
import PaperTackCore
import PaperTackStore

/// The web pages kept with the star in the browser's address, newest first
/// (owner, 2026-12-02: "Yes, bookmarks").
///
/// **Library data, synced** (owner, 2026-12-02: "Sync them through
/// iCloud"): each bookmark is a row of the library
/// (`LibraryStore.webBookmarks`) and, with iCloud Sync on, a record on every
/// device. One per address, web pages only; named after the page's title, or
/// its host when it has none; renamed and removed. Changes go to the library
/// one after another, and the list follows once each is saved, so the star
/// fills when the bookmark is kept.
@MainActor @Observable final class BrowserBookmarks {
    private(set) var bookmarks: [WebBookmark] = []
    @ObservationIgnored private(set) var session: LibrarySession?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var importedFile = false

    /// The app's own, for every window: there is one library per app.
    static let shared = BrowserBookmarks()

    init(session: LibrarySession? = nil) {
        self.session = session
    }

    /// The library to keep bookmarks in. The first time, a bookmarks file
    /// left by a build from before they synced is taken in, then removed.
    func attach(_ session: LibrarySession, legacyFile: URL = BrowserLegacyFiles.bookmarksLocation()) async {
        self.session = session
        if !importedFile {
            importedFile = true
            enqueue { store in try await BrowserLegacyFiles.importBookmarks(from: legacyFile, into: store) }
        }
        await settle()
        await reload()
    }

    /// As the library has it now: after another device's bookmarks arrive.
    func reload() async {
        guard let store = session?.environment?.store, let saved = try? await store.webBookmarks() else { return }
        if saved != bookmarks { bookmarks = saved }
    }

    /// Whether this page is kept: the star is filled.
    func contains(_ url: URL?) -> Bool {
        guard let url else { return false }
        return bookmarks.contains { $0.url == url }
    }

    /// The star: keeps the page, or lets it go if it is kept.
    func toggle(_ url: URL, title: String?) {
        if contains(url) {
            enqueue { try await $0.removeWebBookmarks(at: url) }
        } else {
            enqueue { _ = try await $0.addWebBookmark(url, title: title) }
        }
    }

    /// A new name; an empty one changes nothing.
    func rename(_ bookmark: WebBookmark, to name: String) {
        enqueue { _ = try await $0.renameWebBookmark(bookmark.id, to: name) }
    }

    func remove(_ bookmark: WebBookmark) {
        enqueue { try await $0.removeWebBookmark(bookmark.id) }
    }

    /// What importing a bookmarks file came to.
    enum ImportOutcome: Equatable {
        case added(Int)
        case nothingNew
        case unreadable
    }

    /// A bookmarks file another browser exported (owner, 2026-12-02: "Yes,
    /// import"): its links kept as bookmarks, with their times, the pages
    /// already kept and anything but web pages skipped. A link with no time
    /// keeps the file's order.
    func importFile(at url: URL) async -> ImportOutcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        let found = await Task.detached { BrowserBackup.bookmarks(fromHTML: data) }.value
        guard !found.isEmpty else { return .unreadable }
        let now = Date()
        let entries = found.enumerated().map { index, link in
            (url: link.url, title: link.title, createdAt: link.createdAt ?? now.addingTimeInterval(-Double(index) / 1000))
        }
        await settle()
        guard let store = session?.environment?.store, let added = try? await store.importWebBookmarks(entries) else {
            return .unreadable
        }
        await reload()
        return added > 0 ? .added(added) : .nothingNew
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
}

#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers

/// Bookmarks in the browser, in place of the page, as History is: newest
/// first. A tap opens one in the tab on show; each can be renamed or
/// removed (a swipe on iPhone and iPad, the context menu everywhere).
struct BrowserBookmarksView: View {
    let bookmarks: BrowserBookmarks
    let open: (URL) -> Void
    @State private var renaming: WebBookmark?
    @State private var name = ""
    @State private var choosingFile = false
    @State private var importOutcome: BrowserBookmarks.ImportOutcome?

    var body: some View {
        Group {
            if bookmarks.bookmarks.isEmpty {
                // The import below the empty list, not among its actions: the
                // list's name would be given to the button too.
                VStack(spacing: Theme.Space.sm) {
                    Spacer(minLength: 0)
                    AppEmptyState(title: L10n.webBookmarksTitle, systemImage: "book", description: L10n.webBookmarksEmpty)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("web-bookmarks-empty")
                    importButton
                    Text(L10n.webBookmarksImportHint)
                        .font(.app(.caption))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Space.xl)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        importButton
                    } footer: {
                        Text(L10n.webBookmarksImportHint)
                    }
                    ForEach(Array(bookmarks.bookmarks.enumerated()), id: \.element.id) { index, bookmark in
                        row(bookmark, index: index)
                    }
                }
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.html]) { result in
            if case .success(let url) = result { importFile(at: url) }
        }
        .alert(importOutcome.map(Self.message) ?? "", isPresented: Binding(get: { importOutcome != nil },
                                                                           set: { if !$0 { importOutcome = nil } })) {
            Button(L10n.ok, role: .cancel) {}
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

    private func row(_ bookmark: WebBookmark, index: Int) -> some View {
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

    private var importButton: some View {
        Button(L10n.webBookmarksImport) { startImport() }
            .accessibilityIdentifier("web-bookmarks-import")
    }

    private func startImport() {
        #if DEBUG
        // UI tests: the file at this path, in place of the system's picker.
        if let path = UserDefaults.standard.string(forKey: "PaperTackDebugBookmarksFile") {
            importFile(at: URL(fileURLWithPath: path))
            return
        }
        #endif
        choosingFile = true
    }

    private func importFile(at url: URL) {
        Task { importOutcome = await bookmarks.importFile(at: url) }
    }

    private static func message(_ outcome: BrowserBookmarks.ImportOutcome) -> String {
        switch outcome {
        case .added(let count): L10n.webBookmarksImported(count)
        case .nothingNew: L10n.webBookmarksImportNone
        case .unreadable: L10n.webBookmarksImportFailed
        }
    }

    private func startRenaming(_ bookmark: WebBookmark) {
        name = bookmark.title
        renaming = bookmark
    }
}
#endif
