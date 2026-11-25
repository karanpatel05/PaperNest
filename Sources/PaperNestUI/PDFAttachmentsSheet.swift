import Foundation
import PaperNestCore
import PaperNestImport
import PaperNestStore
import SwiftUI
#if os(iOS)
import QuickLook
import UIKit
#else
import AppKit
import QuickLookUI
#endif

/// Acrobat's Attachments panel: the files carried inside this document's
/// original PDFs (`PDFAttachmentsInLibrary`), each opened, shared, saved or
/// added to the library as a file of its own. Nothing is stored: the list is
/// read from the originals each time it opens.
struct PDFAttachmentsSheet: View {
    let model: DocumentModel
    @Environment(\.dismiss) private var dismiss
    @State private var listing: PDFAttachmentsInLibrary.Listing?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(L10n.attachmentsTitle)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.done) { dismiss() }.accessibilityIdentifier("attachments-done")
                    }
                }
        }
        .task(id: model.pages.map(\.id)) { await load() }
        .toolPanelAppearance()
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 380)
        #endif
    }

    @ViewBuilder private var content: some View {
        if let listing {
            if listing.attachments.isEmpty && listing.unreadableSources == 0 {
                AppEmptyState(title: L10n.attachmentsEmpty, systemImage: "paperclip",
                              description: L10n.attachmentsEmptyDetail)
                    .accessibilityIdentifier("attachments-empty")
            } else {
                Form {
                    if listing.unreadableSources > 0 {
                        Section {
                            Label(L10n.attachmentsMissing, systemImage: "icloud.and.arrow.down")
                                .accessibilityIdentifier("attachments-missing")
                        }
                    }
                    if !listing.attachments.isEmpty {
                        Section {
                            ForEach(Array(listing.attachments.enumerated()), id: \.element.id) { index, attachment in
                                NavigationLink {
                                    PDFAttachmentDetail(model: model, attachment: attachment)
                                } label: {
                                    PDFAttachmentRow(attachment: attachment)
                                }
                                .accessibilityIdentifier("attachment-row-\(index)")
                            }
                        } footer: { Text(L10n.attachmentsNote) }
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .background(EditorChrome.secondaryBackground)
                .accessibilityIdentifier("attachments-list")
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load() async {
        guard let store = model.session.environment?.store else {
            listing = PDFAttachmentsInLibrary.Listing()
            return
        }
        let found = await PDFAttachmentsInLibrary.list(in: model.pages, store: store)
        guard !Task.isCancelled else { return }
        listing = found
    }
}

/// One attachment in the list: its name, then its size, where it is
/// attached, and which file it came from when there are several.
struct PDFAttachmentRow: View {
    let attachment: PDFAttachment

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.sm) {
            Image(systemName: "doc")
                .foregroundStyle(EditorChrome.secondaryText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(verbatim: attachment.name)
                    .lineLimit(2)
                Text(verbatim: PDFAttachmentText.summary(attachment))
                    .font(.app(.caption))
                    .foregroundStyle(EditorChrome.secondaryText)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// What the rows and the details say, in the reader's language.
enum PDFAttachmentText {
    static func size(_ attachment: PDFAttachment) -> String? {
        attachment.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
    }

    static func place(_ attachment: PDFAttachment) -> String {
        switch attachment.place {
        case .file: L10n.attachmentsOnFile
        case .page(_, let number): L10n.attachmentsOnPage(number)
        }
    }

    static func summary(_ attachment: PDFAttachment) -> String {
        ([size(attachment), place(attachment)] + [attachment.source.map(L10n.attachmentsFrom)])
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

/// A copy of an attachment written out for opening or sharing, in a folder
/// of its own that goes when the copy does.
final class PDFAttachmentCopy: Sendable {
    let url: URL

    init(url: URL) { self.url = url }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    /// Where copies are written.
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestAttachments", isDirectory: true)
    }
}

/// One attachment: what it is, and Open, Share, Save a Copy and Add to
/// Library. The file is written out when this opens, unless the original's
/// author keeps its contents in.
struct PDFAttachmentDetail: View {
    let model: DocumentModel
    let attachment: PDFAttachment
    @State private var copy: PDFAttachmentCopy?
    /// A second copy for Save a Copy, which moves the file it is given.
    @State private var saving: PDFAttachmentCopy?
    @State private var problem: String?
    @State private var isPreviewing = false
    @State private var isSaving = false
    @State private var isAdding = false
    @State private var added = false

    var body: some View {
        Form {
            Section {
                if let size = PDFAttachmentText.size(attachment) {
                    LabeledContent(L10n.attachmentsSize) { Text(verbatim: size) }
                }
                if let modified = attachment.modified {
                    LabeledContent(L10n.attachmentsModified) {
                        Text(modified, format: .dateTime.day().month().year().hour().minute())
                    }
                }
                LabeledContent(L10n.attachmentsPlace) { Text(verbatim: PDFAttachmentText.place(attachment)) }
                if let source = attachment.source {
                    LabeledContent(L10n.attachmentsSource) { Text(verbatim: source) }
                }
                if let description = attachment.description {
                    Text(verbatim: description)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("attachment-description")
                }
            }
            Section { actions }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(EditorChrome.secondaryBackground)
        .navigationTitle(attachment.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await prepare() }
        .sheet(isPresented: $isPreviewing) {
            if let copy { PDFAttachmentPreview(copy: copy, title: attachment.name) }
        }
        .fileMover(isPresented: $isSaving, file: saving?.url) { _ in saving = nil }
    }

    @ViewBuilder private var actions: some View {
        if !attachment.mayCopy {
            Text(L10n.attachmentsRestricted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("attachment-restricted")
        } else if let problem {
            Text(problem)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("attachment-error")
        } else if let copy {
            Button { isPreviewing = true } label: { Label(L10n.attachmentsOpen, systemImage: "eye") }
                .accessibilityIdentifier("attachment-open")
            ShareLink(item: copy.url) { Label(L10n.attachmentsShare, systemImage: "square.and.arrow.up") }
                .accessibilityIdentifier("attachment-share")
            Button { Task { await saveCopy() } } label: {
                Label(L10n.attachmentsSave, systemImage: "folder")
            }
            .accessibilityIdentifier("attachment-save")
            Button { Task { await addToLibrary() } } label: {
                Label(added ? L10n.attachmentsAdded : L10n.attachmentsAdd,
                      systemImage: added ? "checkmark.circle.fill" : "plus.square.on.square")
            }
            .disabled(isAdding || added)
            .accessibilityValue(added ? L10n.attachmentsAdded : "")
            .accessibilityIdentifier("attachment-add")
        } else {
            ProgressView()
        }
    }

    private func write() async throws -> PDFAttachmentCopy {
        guard let store = model.session.environment?.store else { throw PDFAttachmentsInLibrary.Failure.unreadable }
        let url = try await PDFAttachmentsInLibrary.extract(attachment, store: store, into: PDFAttachmentCopy.directory)
        return PDFAttachmentCopy(url: url)
    }

    private func prepare() async {
        guard attachment.mayCopy, copy == nil else { return }
        do {
            copy = try await write()
        } catch {
            problem = Self.message(for: error)
        }
    }

    private func saveCopy() async {
        do {
            saving = try await write()
            isSaving = true
        } catch {
            problem = Self.message(for: error)
        }
    }

    /// A PDF or a picture becomes a document; anything else is kept as the
    /// file it is. Beside this document, in its folder.
    private func addToLibrary() async {
        guard let environment = model.session.environment, let copy, !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
        let folder = model.item?.folderID
        do {
            do {
                _ = try await environment.importer.importItem(.file(copy.url), folderID: folder)
            } catch ImportError.unsupportedType, ImportError.passwordRequired {
                _ = try await FileItemImporter(store: environment.store).importFile(at: copy.url, into: folder)
            }
            model.session.didChange()
            added = true
        } catch {
            problem = L10n.attachmentsAddFailed
        }
    }

    private static func message(for error: any Error) -> String {
        switch error as? PDFAttachmentsInLibrary.Failure {
        case .notOnDevice: L10n.attachmentsNotOnDevice
        case .tooLarge: L10n.attachmentsTooLarge
        case .notAllowed: L10n.attachmentsRestricted
        case .unreadable, nil: L10n.attachmentsUnreadable
        }
    }
}

/// The system's preview of an attachment, read-only.
struct PDFAttachmentPreview: View {
    let copy: PDFAttachmentCopy
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AttachmentQuickLook(copy: copy, title: title)
                .accessibilityIdentifier("attachment-preview")
                .navigationTitle(title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.done) { dismiss() }.accessibilityIdentifier("attachment-preview-done")
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 480)
        #endif
    }
}

#if os(iOS)
private struct AttachmentQuickLook: UIViewControllerRepresentable {
    let copy: PDFAttachmentCopy
    let title: String

    func makeCoordinator() -> Coordinator { Coordinator(copy: copy, title: title) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        return preview
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource, QLPreviewItem {
        // Kept alive until the system's controller lets go of it too.
        let copy: PDFAttachmentCopy
        let title: String

        init(copy: PDFAttachmentCopy, title: String) {
            self.copy = copy
            self.title = title
        }

        nonisolated var previewItemURL: URL? { copy.url }
        nonisolated var previewItemTitle: String? { title }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { self }
    }
}
#else
private struct AttachmentQuickLook: NSViewRepresentable {
    let copy: PDFAttachmentCopy
    let title: String

    func makeCoordinator() -> Coordinator { Coordinator(copy: copy, title: title) }

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.shouldCloseWithWindow = false
        view.previewItem = context.coordinator
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
        view.close()
    }

    final class Coordinator: NSObject, QLPreviewItem {
        let copy: PDFAttachmentCopy
        let title: String

        init(copy: PDFAttachmentCopy, title: String) {
            self.copy = copy
            self.title = title
        }

        var previewItemURL: URL? { copy.url }
        var previewItemTitle: String? { title }
    }
}
#endif
