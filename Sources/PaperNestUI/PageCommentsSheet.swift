import PaperNestCore
import PaperNestStore
import SwiftUI

struct PageCommentsSheet: View {
    let model: DocumentModel
    let pageID: PageID
    let undoManager: UndoManager?
    @Environment(\.dismiss) private var dismiss
    @State private var comments: [PageObject] = []
    @State private var draft: PageCommentDraft?
    @State private var failed = false
    @State private var available = false
    /// Notes the file still draws that cannot be edited (a PDF imported
    /// before notes were taken in at import), across the whole document.
    @State private var notesWaiting = 0
    @State private var takingIn = false
    @State private var takeInFailed = false

    var body: some View {
        NavigationStack {
            Form {
                if notesWaiting > 0 {
                    Section {
                        addRow(L10n.pdfNotesMakeEditable, symbol: "square.and.arrow.down.on.square", id: "comment-take-in-notes") {
                            Task { await takeIn() }
                        }
                        .accessibilityValue(Text(verbatim: "\(notesWaiting)"))
                        .disabled(takingIn)
                    } footer: { Text(L10n.pdfNotesMakeEditableFooter).foregroundStyle(Color.primary) }
                }
                Section {
                    addRow(L10n.commentAdd, symbol: "plus.bubble", id: "comment-add") {
                        draft = PageCommentDraft(model: model, pageID: pageID, original: nil, undoManager: undoManager)
                    }
                    // A note at a spot: the page takes the next tap, then the
                    // note is written.
                    addRow(L10n.placedNotePlace, symbol: "mappin.and.ellipse", id: "comment-place-new") {
                        model.notePlacement = .newNote(on: pageID)
                    }
                    if comments.isEmpty {
                        Text(L10n.commentEmpty).foregroundStyle(.primary)
                            .accessibilityIdentifier("comments-empty")
                    }
                    ForEach(comments) { comment in
                        Button { draft = PageCommentDraft(model: model, pageID: pageID, original: comment, undoManager: undoManager) } label: {
                            HStack {
                                Text(comment.commentText ?? "").lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                if comment.commentSpot != nil {
                                    Image(systemName: "mappin")
                                        .font(.app(.caption).weight(.semibold))
                                        .foregroundStyle(EditorChrome.purple)
                                        .accessibilityLabel(L10n.placedNoteOnPage)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.app(.caption).weight(.semibold))
                                    .foregroundStyle(EditorChrome.secondaryText)
                            }
                            .frame(minHeight: 44)
                            .padding(10)
                            .background(EditorChrome.surface, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("comment-row-\(comment.id.rawValue)")
                        .disabled(!available || model.isChangingNotebookPage)
                    }
                } footer: { Text(L10n.commentPrivacy).foregroundStyle(Color.primary) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(EditorChrome.secondaryBackground)
            .navigationTitle(L10n.comments)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.done) { dismiss() }.accessibilityIdentifier("comments-done")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        NotebookHistoryActions(undoManager: undoManager, busy: model.isChangingNotebookPage,
                                               historyRevision: model.historyRevision)
                    } label: { Label(L10n.more, systemImage: "ellipsis.circle") }
                    .accessibilityIdentifier("comments-history")
                }
            }
            .task(id: model.session.changeToken) { await reload() }
            // Place on Page and Move hand the page the next tap. Closed here
            // alone, which closes an editor open over the list with it: two
            // dismissals at once can leave this sheet over the waiting page.
            .onChange(of: model.notePlacement != nil) { _, placing in
                if placing { dismiss() }
            }
            .sheet(item: $draft) { draft in
                CommentEditorSheet(draft: draft)
            }
            .alert(L10n.genericErrorTitle, isPresented: $failed) {
                Button(L10n.ok) {}
            } message: { Text(L10n.commentPageUnavailable) }
            .alert(L10n.genericErrorTitle, isPresented: $takeInFailed) {
                Button(L10n.ok) {}
            } message: { Text(L10n.pdfNotesFailed) }
        }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }

    private func addRow(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(EditorChrome.purple)
                    .accessibilityHidden(true)
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(10)
                .background(EditorChrome.lavender, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .disabled(!available || model.isChangingNotebookPage)
    }

    private func takeIn() async {
        takingIn = true
        defer { takingIn = false }
        do {
            try await model.takeInPDFNotes(undoManager: undoManager)
        } catch {
            takeInFailed = true
        }
    }

    private func reload() async {
        do {
            let loaded = try await model.comments(on: pageID)
            guard !Task.isCancelled else { return }
            comments = loaded
            available = true
            let waiting = await model.pdfNotesWaiting()
            guard !Task.isCancelled else { return }
            notesWaiting = waiting
        } catch {
            guard !Task.isCancelled else { return }
            available = false
            failed = true
        }
    }
}

struct CommentEditorSheet: View {
    @Bindable var draft: PageCommentDraft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $draft.text)
                        .frame(minHeight: 180)
                        .padding(8)
                        .scrollContentBackground(.hidden)
                        .background(EditorChrome.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(EditorChrome.border, lineWidth: 1) }
                        .accessibilityLabel(L10n.commentBody)
                        .accessibilityIdentifier("comment-text")
                } header: { Text(L10n.commentBody) }
                  footer: { Text(L10n.commentLimit) }
                if draft.original != nil {
                    // Put on the page or moved there by a tap, once the words
                    // are saved; or taken off it, kept for the whole page.
                    Section {
                        Button(draft.isPlaced ? L10n.placedNoteMove : L10n.placedNotePlace) {
                            _ = draft.beginPlacing()
                        }
                        .disabled(draft.hasUnsavedWords)
                        .accessibilityIdentifier("comment-place")
                        if draft.isPlaced {
                            Button(L10n.placedNoteRemove) { Task { if await draft.save(unpinning: true) { dismiss() } } }
                                .disabled(!draft.valid)
                                .accessibilityIdentifier("comment-unpin")
                        }
                    } footer: {
                        if draft.hasUnsavedWords { Text(L10n.placedNoteSaveFirst) }
                    }
                }
                Section {
                    if draft.original != nil {
                        Button(L10n.delete, role: .destructive) { Task { if await draft.save(deleting: true) { dismiss() } } }
                            .accessibilityIdentifier("comment-delete")
                    }
                } footer: { Text(L10n.commentPrivacy) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(EditorChrome.secondaryBackground)
            .disabled(draft.saving)
            .navigationTitle(L10n.commentBody)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }.disabled(draft.saving)
                        .accessibilityIdentifier("comment-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.commentSave) { Task { if await draft.save() { dismiss() } } }
                        .disabled(draft.saving || !draft.valid || draft.cleanText == draft.original?.commentText)
                        .accessibilityIdentifier("comment-save")
                }
            }
            .interactiveDismissDisabled(draft.saving)
            .alert(L10n.genericErrorTitle, isPresented: $draft.failed) {
                if draft.canSaveAsNew {
                    Button(L10n.commentSaveAsNew) { Task { if await draft.save(asNew: true) { dismiss() } } }
                        .accessibilityIdentifier("comment-save-as-new")
                }
                Button(L10n.ok, role: .cancel) {}
            } message: { Text(draft.errorMessage) }
        }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 400)
        #endif
    }
}
