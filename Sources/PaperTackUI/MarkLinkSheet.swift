import PaperTackCore
import PaperTackStore
import SwiftUI

/// Marks someone asked to link: the lasso's selection, on the page it is on.
struct MarkLinkRequest: Identifiable {
    let id = UUID()
    let objects: [PageObject]
    let page: Page
}

/// Where a lassoed selection should lead: a page of this document or of
/// another, or a web address. Nothing is written until Link; Cancel leaves
/// the marks as they were. The choices are inline rows, not pop-up menus,
/// which cut French and Spanish short on a phone.
struct MarkLinkSheet: View {
    let model: DocumentModel
    let request: MarkLinkRequest
    let undoManager: UndoManager?
    /// Called once the link is saved.
    let linked: () -> Void
    @Environment(\.dismiss) private var dismiss

    enum Kind: Hashable { case page, web }

    @State private var kind: Kind = .page
    @State private var documents: [PaperTackCore.LibraryItem] = []
    @State private var documentID: ItemID?
    @State private var pages: [Page] = []
    @State private var pageID: PageID?
    @State private var address = ""
    @State private var isSaving = false
    @State private var failure: String?
    @State private var isChoosingDocument = false

    private var webAddress: URL? { MarkLink.webAddress(from: address) }

    private var target: PageLink.Target? {
        switch kind {
        case .page: pageID.map { .page($0) }
        case .web: webAddress.map { .url($0) }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L10n.markLinkKind) {
                    choice(L10n.markLinkKindPage, isOn: kind == .page, id: "marklink-kind-page") { kind = .page }
                    choice(L10n.markLinkKindWeb, isOn: kind == .web, id: "marklink-kind-web") { kind = .web }
                }
                switch kind {
                case .page: pageSections
                case .web: webSection
                }
            }
            .navigationTitle(L10n.markLinkTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationDestination(isPresented: $isChoosingDocument) { documentList }
            .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        }
        .task { await prepare() }
        .onChange(of: documentID) { _, id in
            guard let id else { return }
            Task { await loadPages(of: id) }
        }
        .alert(L10n.genericErrorTitle, isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(L10n.ok, role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    // MARK: A page

    @ViewBuilder private var pageSections: some View {
        Section(L10n.markLinkDocument) {
            Button { isChoosingDocument = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: documentName(documentID)).foregroundStyle(Theme.primaryText)
                        if documentID == model.itemID {
                            Text(L10n.markLinkThisDocument).font(.app(.caption)).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("marklink-document")
            .accessibilityValue(documentName(documentID))
        }
        Section(L10n.markLinkPage) {
            if pages.isEmpty {
                Text(L10n.markLinkNoPages).foregroundStyle(Theme.secondaryText)
            }
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                Button { pageID = page.id } label: {
                    HStack(spacing: 12) {
                        PageImageView(page: page, pixelSize: 96)
                            .frame(width: 30, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.separator) }
                            .accessibilityHidden(true)
                        Text(L10n.markLinkPageNumber(index + 1)).foregroundStyle(Theme.primaryText)
                        Spacer()
                        if pageID == page.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.markLinkPageNumber(index + 1))
                .accessibilityIdentifier("marklink-page-\(index + 1)")
                .accessibilityValue(pageID == page.id ? L10n.selectionOn : L10n.selectionOff)
                .accessibilityAddTraits(pageID == page.id ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    private var documentList: some View {
        List(documents) { document in
            Button {
                if documentID != document.id { pageID = nil }
                documentID = document.id
                isChoosingDocument = false
            } label: {
                HStack {
                    Image(systemName: document.kind == .notebook ? "book.closed" : "doc")
                        .foregroundStyle(Theme.secondaryText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: document.name).foregroundStyle(Theme.primaryText)
                        if document.id == model.itemID {
                            Text(L10n.markLinkThisDocument).font(.app(.caption)).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    Spacer()
                    if documentID == document.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("marklink-document-row")
            .accessibilityValue(documentID == document.id ? L10n.selectionOn : L10n.selectionOff)
        }
        .navigationTitle(L10n.markLinkDocument)
    }

    // MARK: A web address

    private var webSection: some View {
        Section {
            TextField(L10n.markLinkAddress, text: $address, prompt: Text(L10n.markLinkAddressPlaceholder))
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { save() }
                .accessibilityIdentifier("marklink-address")
        } header: {
            Text(L10n.markLinkAddress)
        } footer: {
            if !address.trimmingCharacters(in: .whitespaces).isEmpty, webAddress == nil {
                Text(L10n.markLinkAddressInvalid).accessibilityIdentifier("marklink-address-invalid")
            }
        }
    }

    // MARK: Actions

    /// Cancel and Link at the foot, as the lasso's other sheets have them; one
    /// above the other when the text is too large for them side by side.
    private var actions: some View {
        let cancel = Button(L10n.cancel) { dismiss() }
            .accessibilityIdentifier("marklink-cancel")
        let link = Button(L10n.markLinkSave) { save() }
            .buttonStyle(.borderedProminent)
            .disabled(target == nil || isSaving)
            .accessibilityIdentifier("marklink-save")
        return ViewThatFits(in: .horizontal) {
            HStack {
                cancel
                Spacer()
                link
            }
            VStack(spacing: 10) {
                link.frame(maxWidth: .infinity)
                cancel
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func choice(_ title: String, isOn: Bool, id: String, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack {
                Text(title).foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityValue(isOn ? L10n.selectionOn : L10n.selectionOff)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func documentName(_ id: ItemID?) -> String {
        documents.first { $0.id == id }?.name ?? model.item?.name ?? ""
    }

    /// Starts from the selection's own link when every mark shares one, so
    /// Edit Link… opens on where it leads now; otherwise on this document.
    private func prepare() async {
        documents = await model.linkableDocuments()
        let targets = Set(request.objects.map { $0.link?.target })
        var startDocument = model.itemID
        if targets.count == 1, let current = targets.first ?? nil {
            switch current {
            case .url(let url):
                kind = .web
                address = url.absoluteString
            case .page(let id):
                switch await model.destination(of: MarkLink(target: current)) {
                case .page: pageID = id
                case .otherDocument(let item, _):
                    startDocument = item
                    pageID = id
                default: break
                }
            }
        }
        documentID = startDocument
        await loadPages(of: startDocument)
    }

    private func loadPages(of id: ItemID) async {
        let found = await model.linkablePages(of: id)
        guard documentID == id else { return }
        pages = found
    }

    private func save() {
        guard let target, !isSaving else { return }
        isSaving = true
        Task {
            do {
                try await model.linkSelection(request.objects, to: target, on: request.page, undoManager: undoManager)
                linked()
                dismiss()
            } catch StoreError.pageObjectsChanged {
                failure = L10n.markupChanged
            } catch StoreError.linkTargetMissing {
                failure = L10n.markLinkMissing
            } catch {
                failure = PresentedError.saveFailed().message
            }
            isSaving = false
        }
    }
}
