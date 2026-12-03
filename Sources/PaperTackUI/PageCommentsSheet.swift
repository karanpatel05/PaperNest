import PaperTackCore
import PaperTackStore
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
                                if !comment.commentReplies.isEmpty {
                                    replyCount(comment.commentReplies.count)
                                }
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

    /// How many replies a comment has, beside its words.
    private func replyCount(_ count: Int) -> some View {
        HStack(spacing: Theme.Space.xxs) {
            Image(systemName: "arrowshape.turn.up.left")
            Text(verbatim: "\(count)")
        }
        .font(.app(.caption).weight(.semibold))
        .foregroundStyle(EditorChrome.secondaryText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.commentReplyCount(count))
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
    /// Read Only (`DocumentModel.isReadOnly`): the note and its replies are
    /// shown, to read; nothing in them changes.
    var isReadOnly = false
    @Environment(\.dismiss) private var dismiss
    /// The reply being written or changed, in its own editor.
    @State private var replying: ReplyEditing?

    struct ReplyEditing: Identifiable {
        let id = UUID()
        /// Nil for a new reply.
        let reply: CommentReply?
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isReadOnly {
                        Text(verbatim: draft.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("comment-text")
                    } else {
                    TextEditor(text: $draft.text)
                        .frame(minHeight: 180)
                        .padding(8)
                        .scrollContentBackground(.hidden)
                        .background(EditorChrome.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(EditorChrome.border, lineWidth: 1) }
                        .accessibilityLabel(L10n.commentBody)
                        .accessibilityIdentifier("comment-text")
                    }
                } header: { Text(L10n.commentBody) }
                  footer: { if !isReadOnly { Text(L10n.commentLimit) } }
                if isReadOnly, !draft.replies.isEmpty {
                    Section {
                        ForEach(Array(draft.replies.enumerated()), id: \.element.id) { index, reply in
                            CommentReplyRow(reply: reply).accessibilityIdentifier("comment-reply-\(index)")
                        }
                    } header: { Text(L10n.commentReplies) }
                }
                if draft.original != nil && !isReadOnly {
                    // Saved as each is written, under the comment as saved;
                    // words typed above and not yet saved are kept.
                    Section {
                        ForEach(Array(draft.replies.enumerated()), id: \.element.id) { index, reply in
                            Button { replying = ReplyEditing(reply: reply) } label: { CommentReplyRow(reply: reply) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("comment-reply-\(index)")
                        }
                        Button { replying = ReplyEditing(reply: nil) } label: {
                            Label(L10n.commentReplyAdd, systemImage: "arrowshape.turn.up.left")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("comment-reply-add")
                    } header: { Text(L10n.commentReplies) }
                      footer: { Text(L10n.commentRepliesNote) }
                }
                if draft.original != nil && !isReadOnly {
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
                    if draft.original != nil && !isReadOnly {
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
                    // Done once nothing typed here is waiting: replies are
                    // saved as they are written.
                    Button(draft.original != nil && !draft.hasUnsavedWords ? L10n.done : L10n.cancel) { dismiss() }
                        .disabled(draft.saving)
                        .accessibilityIdentifier("comment-cancel")
                }
                if !isReadOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.commentSave) { Task { if await draft.save() { dismiss() } } }
                            .disabled(draft.saving || !draft.valid || draft.cleanText == draft.original?.commentText)
                            .accessibilityIdentifier("comment-save")
                    }
                }
            }
            .interactiveDismissDisabled(draft.saving)
            .sheet(item: $replying) { editing in
                CommentReplyEditorSheet(draft: draft, reply: editing.reply)
            }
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

/// One reply under a comment: who wrote it when the file named them, when,
/// and its words.
struct CommentReplyRow: View {
    let reply: CommentReply

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                if reply.author != nil || reply.date != nil {
                    HStack(spacing: Theme.Space.xs) {
                        if let author = reply.author {
                            Text(verbatim: author).font(.app(.caption).weight(.semibold))
                        }
                        if let date = reply.date {
                            Text(date, format: .dateTime.day().month().year().hour().minute())
                                .font(.app(.caption))
                                .foregroundStyle(EditorChrome.secondaryText)
                        }
                    }
                }
                Text(verbatim: reply.text)
                    .lineLimit(6)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Space.xs)
            Image(systemName: "chevron.right")
                .font(.app(.caption).weight(.semibold))
                .foregroundStyle(EditorChrome.secondaryText)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Writes a new reply or changes one, or deletes it. Saved straight away,
/// each an undo step of its own; the comment editor below stays open.
struct CommentReplyEditorSheet: View {
    let draft: PageCommentDraft
    /// Nil for a new reply.
    let reply: CommentReply?
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false
    @State private var problem: String?

    init(draft: PageCommentDraft, reply: CommentReply?) {
        self.draft = draft
        self.reply = reply
        _text = State(initialValue: reply?.text ?? "")
    }

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !saving && !clean.isEmpty && clean.count <= CommentReply.maximumLength && clean != reply?.text
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .padding(Theme.Space.xs)
                        .scrollContentBackground(.hidden)
                        .background(EditorChrome.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(EditorChrome.border, lineWidth: 1)
                        }
                        .accessibilityLabel(L10n.commentReply)
                        .accessibilityIdentifier("comment-reply-text")
                } header: { Text(L10n.commentReply) }
                  footer: { Text(L10n.commentReplyLimit) }
                if reply != nil {
                    Section {
                        Button(L10n.commentReplyDelete, role: .destructive) { save(deleting: true) }
                            .accessibilityIdentifier("comment-reply-delete")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(EditorChrome.secondaryBackground)
            .disabled(saving)
            .navigationTitle(L10n.commentReply)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }.disabled(saving)
                        .accessibilityIdentifier("comment-reply-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.commentSave) { save(deleting: false) }
                        .disabled(!canSave)
                        .accessibilityIdentifier("comment-reply-save")
                }
            }
            .interactiveDismissDisabled(saving)
            .alert(L10n.genericErrorTitle, isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(L10n.ok, role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }

    private func save(deleting: Bool) {
        guard !saving else { return }
        saving = true
        Task {
            let failure = await draft.saveReply(reply?.id, text: deleting ? nil : clean)
            saving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}
