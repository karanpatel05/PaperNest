import SwiftUI

/// Menu bar commands (Mac) and hardware-keyboard shortcuts (iPad).
public struct PaperTackCommands: Commands {
    @FocusedValue(\.libraryModel) private var focusedLibrary
    @FocusedValue(\.documentCommands) private var focusedDocument
    @FocusedValue(\.documentPrinter) private var focusedPrinter
    @FocusedValue(\.readerBookmarks) private var focusedBookmarks
    @FocusedValue(\.readAloud) private var focusedReadAloud
    /// Behind the app lock nothing answers a shortcut: with nothing to act
    /// on, every command below turns itself off.
    private let isLocked: Bool

    private var library: LibraryModel? { isLocked ? nil : focusedLibrary }
    private var document: DocumentCommandContext? { isLocked ? nil : focusedDocument }
    private var printer: DocumentPrinter? { isLocked ? nil : focusedPrinter }
    private var bookmarks: ReaderBookmarks? { isLocked ? nil : focusedBookmarks }
    private var readAloud: ReadAloud? { isLocked ? nil : focusedReadAloud }
    /// The focused document, unless it is read only: the items that change
    /// its pages act on this one.
    private var editable: DocumentCommandContext? { document?.model.isReadOnly == true ? nil : document }

    public init(isLocked: Bool = false) { self.isLocked = isLocked }

    /// Import… is ⌘O on the Mac. On iPhone and iPad, UIKit gives an app that
    /// declares document types its own File ▸ Open… on ⌘O, and that took the
    /// key: UIKit logged the clash at every launch and ⌘O did nothing
    /// (accessibility pass, 2026-12-04). There Import… is ⌥⌘O (owner,
    /// 2026-12-04); ⇧⌘O stays Add Pages everywhere.
    static var importModifiers: EventModifiers {
        #if os(iOS)
        [.command, .option]
        #else
        .command
        #endif
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(L10n.importFiles) {
                Task { @MainActor in
                    guard await document?.beforeAction?() ?? true else { return }
                    library?.isShowingFileImporter = true
                }
            }
            .keyboardShortcut("o", modifiers: Self.importModifiers)
            .disabled(library == nil)

            Button(L10n.addPages) { editable?.showAddPages() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(editable == nil)

            Button(L10n.export) { document?.showExport() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(document?.model.pages.isEmpty ?? true)
        }

        // File > Print…, where every Mac app keeps it, and ⌘P on an iPad's
        // keyboard. SwiftUI puts nothing there by itself.
        CommandGroup(replacing: .printItem) {
            Button(L10n.printMenu) {
                let printer = printer
                run { printer?.print($0.model.itemID, in: $0.model.session.environment) }
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(printer == nil || (document?.model.pages.isEmpty ?? true))
        }

        CommandMenu(L10n.menuPage) {
            // Contents is document-level rather than page-level, but this is
            // the menu that already carries the document's structure — moving
            // and deleting pages — and jumping to a section belongs with
            // those. Deliberately without a keyboard shortcut: this project
            // has been bitten by clashes with system ones, and the simulator
            // that logs them cannot run here today.
            Button(L10n.outline) { document?.showOutline() }
                .disabled(document?.model.pages.isEmpty ?? true)
            // Find has ⌘F, but on the editor's own button: the system keeps
            // a Find submenu under Edit with the same key, and two menu
            // items sharing one is the clash this project has met before.
            Button(L10n.findMenu) { document?.showFind() }
                .disabled(document?.model.pages.isEmpty ?? true)
            Button(L10n.goToPage) { document?.showGoToPage() }
                .disabled((document?.model.pages.count ?? 0) < 2)
            // ⌘D, as in Preview and Safari. Marks the page being read, or
            // takes its mark away.
            Button(bookmarks?.isBookmarked(document?.model.selectedPageID) == true
                   ? L10n.bookmarkRemove : L10n.bookmarkAdd) {
                let bookmarks = bookmarks
                run { await bookmarks?.toggle(on: $0.model.selectedPageID) }
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(bookmarks == nil || document?.model.selectedPage == nil)
            Button(L10n.bookmarkList) {
                let bookmarks = bookmarks
                run { _ in bookmarks?.isShowingList = true }
            }
            .disabled(bookmarks == nil || (document?.model.pages.isEmpty ?? true))
            // No shortcut: the system has its own Edit > Speech, and this
            // project has been bitten by clashing keys before.
            Button(readAloud?.isActive == true ? L10n.readAloudStop : L10n.readAloudMenu) {
                let readAloud = readAloud
                run { readAloud?.toggle(reading: $0.model) }
            }
            .disabled(readAloud == nil || (document?.model.pages.isEmpty ?? true))
            Button(L10n.textBox) { editable?.showTextBox() }
                .disabled(editable?.model.selectedPage == nil)
            Button(L10n.insertImage) { editable?.showInsertImage() }
                .disabled(editable?.model.selectedPage == nil)
            Divider()
            Button(L10n.rotateLeft) { edit { await $0.model.rotate(clockwise: false, undoManager: $0.undoManager) } }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(editable?.model.selectedPage == nil)
            Button(L10n.rotateRight) { edit { await $0.model.rotate(clockwise: true, undoManager: $0.undoManager) } }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(editable?.model.selectedPage == nil)
            Button(L10n.replacePageWithFile) { editable?.showReplacePage() }
                .disabled(editable?.model.selectedPage == nil)
            Button(L10n.cropMenuItem) { editable?.showCrop() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(editable?.model.selectedPage == nil)
            Divider()
            Button(L10n.movePageUp) { edit { await $0.model.moveSelected(by: -1, undoManager: $0.undoManager) } }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled((editable?.model.selectedIndex ?? 0) == 0)
            Button(L10n.movePageDown) { edit { await $0.model.moveSelected(by: 1, undoManager: $0.undoManager) } }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(editable.map { ($0.model.selectedIndex ?? Int.max) >= $0.model.pages.count - 1 } ?? true)
            Divider()
            Button(L10n.revertToOriginal) { edit { await $0.model.revertToOriginal(undoManager: $0.undoManager) } }
                .disabled(editable?.model.selectedPage?.transform == .identity || editable?.model.selectedPage == nil)
            Button(L10n.deletePage) { edit { await $0.model.deleteSelectedPage(undoManager: $0.undoManager) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(editable?.model.selectedPage == nil)
        }
    }

    /// `run`, for an item that changes the pages: refused once the document
    /// is read only, even if the menu was opened before.
    private func edit(_ action: @escaping @MainActor (DocumentCommandContext) async -> Void) {
        run { document in
            guard !document.model.isReadOnly else { return }
            await action(document)
        }
    }

    private func run(_ action: @escaping @MainActor (DocumentCommandContext) async -> Void) {
        guard let document else { return }
        Task { @MainActor in
            guard await document.beforeAction?() ?? true else { return }
            await action(document)
        }
    }
}
