import PaperTackCore
import PaperTackRender
import SwiftUI

/// A document's contents, for jumping to a section: the table of contents
/// the file carries, then the reader's own bookmarks, which Add This Page…
/// adds with a name (owner, 2026-12-03, GoodNotes' "add to outline").
///
/// **Read from the file, not built here.** `PageRenderer.outline(for:)` gathers
/// what the PDF itself declares and drops any entry whose page is gone, so an
/// entry points at a page the document still shows. Entries keep the author's
/// order and nesting, which means a reordered document's contents will not
/// ascend — that is a true description of the file rather than a re-sort, and
/// inventing an order here would be a worse answer than the real one.
struct DocumentOutlineSheet: View {
    /// The document itself rather than a copy of its pages.
    ///
    /// Taking `[Page]` at construction looked simpler and was wrong: SwiftUI
    /// builds a sheet's content when it is presented, so a sheet opened before
    /// the document's pages had loaded kept an empty snapshot and reported
    /// "no contents" for a document that plainly has some. Found by opening it
    /// through the `-PaperTackDebugShowOutline` hook, which gets there first.
    let model: DocumentModel
    /// The reader's bookmarks, listed after the file's own contents.
    let bookmarks: ReaderBookmarks
    let select: (PageID) -> Void

    @Environment(LibrarySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [DocumentOutlineEntry]?
    /// The page Add This Page… is naming.
    @State private var naming: PageID?
    @State private var name = ""

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.outline)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.done) { dismiss() }
                            .accessibilityIdentifier("outline-done")
                    }
                }
                // Keyed on the page count so a document still
                // loading is read again once its pages arrive.
                .task(id: model.pages.count) { await load() }
                .alert(L10n.bookmarkAdd, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }),
                       presenting: naming) { page in
                    TextField(L10n.renamePlaceholder, text: $name)
                        .accessibilityIdentifier("contents-name")
                    Button(L10n.cancel, role: .cancel) {}
                    Button(L10n.ok) {
                        let chosen = name
                        Task { await bookmarks.add(on: page, name: chosen) }
                    }
                    .accessibilityIdentifier("contents-name-save")
                } message: { _ in
                    Text(L10n.bookmarkRenameMessage)
                }
        }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 420, minHeight: 320, idealHeight: 420)
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if let entries {
            if entries.isEmpty && bookmarks.bookmarks.isEmpty {
                // Carrying no contents is something a file simply is, not a
                // fault — and a file that could not be read says the same
                // rather than having an outline invented for it. The reader
                // can still list pages of their own.
                VStack(spacing: 12) {
                    Text(L10n.outlineEmpty)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("outline-empty")
                    Text(L10n.bookmarkEmptyDetail)
                        .font(.app(.footnote))
                        .foregroundStyle(.secondary)
                    addPageButton
                }
                .multilineTextAlignment(.center)
                .padding()
            } else {
                List {
                    if !entries.isEmpty {
                        Section {
                            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                                outlineRow(entry, index: index)
                            }
                        }
                    }
                    Section {
                        ForEach(Array(bookmarks.bookmarks.enumerated()), id: \.element.id) { index, bookmark in
                            bookmarkRow(bookmark, index: index)
                        }
                        if !bookmarks.isBookmarked(model.selectedPageID) {
                            addPageButton
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(L10n.bookmarkTitle)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(EditorChrome.secondaryBackground)
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private func outlineRow(_ entry: DocumentOutlineEntry, index: Int) -> some View {
        Button {
            if let pageID = Self.pageToSelect(entry, in: model.pages) { select(pageID) }
            dismiss()
        } label: {
            row(systemImage: "text.alignleft", title: entry.title, detail: nil)
                // The nesting the file declares, held to a few steps so a
                // deeply nested heading keeps a readable text width on a phone.
                .padding(.leading, CGFloat(min(entry.depth, 4)) * 14)
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("outline-entry-\(index)")
        .accessibilityValue(entry.title)
    }

    /// A bookmark: its name, or its page, and the page it is on.
    private func bookmarkRow(_ bookmark: Bookmark, index: Int) -> some View {
        let title = ReaderBookmarks.title(of: bookmark, in: model.pages)
        let page = bookmark.name.isEmpty ? nil : ReaderBookmarks.pageTitle(of: bookmark, in: model.pages)
        return Button {
            if model.pages.contains(where: { $0.id == bookmark.pageID }) { select(bookmark.pageID) }
            dismiss()
        } label: {
            row(systemImage: "bookmark.fill", title: title, detail: page)
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("contents-bookmark-\(index)")
        .accessibilityLabel(title)
        .accessibilityValue(page ?? "")
    }

    private func row(systemImage: String, title: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .font(.app(.caption)).foregroundStyle(EditorChrome.purple)
                .accessibilityHidden(true)
            Text(title)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(detail)
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(EditorChrome.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    /// The page on show, as a bookmark with a name of its own.
    private var addPageButton: some View {
        Button {
            name = ""
            naming = model.selectedPageID
        } label: {
            Label(L10n.outlineAddPage, systemImage: "plus")
        }
        .disabled(model.selectedPageID == nil)
        .accessibilityIdentifier("contents-add-page")
    }

    /// The page an entry should open, or nil when it is no longer there.
    ///
    /// The engine drops entries for deleted pages as it reads the outline, but
    /// this sheet holds what it read. A page deleted while the sheet is open
    /// would otherwise select an id the document no longer has, leaving the
    /// editor showing nothing at all.
    nonisolated static func pageToSelect(_ entry: DocumentOutlineEntry, in pages: [Page]) -> PageID? {
        pages.contains { $0.id == entry.pageID } ? entry.pageID : nil
    }

    private func load() async {
        guard let renderer = session.environment?.renderer else {
            entries = []
            return
        }
        // A file this cannot read has no contents to show, which is the same
        // answer as a file that carries none; neither is worth an alert over a
        // view whose whole job is navigation.
        entries = (try? await renderer.outline(for: model.pages)) ?? []
    }
}
