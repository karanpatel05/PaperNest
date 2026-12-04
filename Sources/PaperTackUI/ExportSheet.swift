import PaperTackCore
import PaperTackExport
import PaperTackStore
import SwiftUI
import UniformTypeIdentifiers

/// Loads an item's current pages, then shows the export options.
struct ExportLoader: View {
    let itemID: ItemID
    let currentPageID: PageID?
    /// Opens with this format chosen — "Convert" in Document Tools opens
    /// here with Word selected. Every gate still applies when it exports.
    var initialFormat: ExportFormat? = nil
    var isEmbedded = false
    var onClose: (() -> Void)? = nil
    @Environment(LibrarySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: (PaperTackCore.LibraryItem, [Page], DocumentPermissions)?
    @State private var failed = false

    var body: some View {
        Group {
            if let (item, pages, permissions) = loaded {
                ExportSheet(itemName: item.name, pages: pages, currentPageID: currentPageID, permissions: permissions,
                            initialFormat: initialFormat, isEmbedded: isEmbedded, onClose: onClose)
            } else if failed {
                VStack(spacing: 12) {
                    Text(L10n.exportFailed)
                    Button(L10n.done) { close() }
                }
                .padding(40)
            } else {
                ProgressView().padding(40)
            }
        }
        .task {
            guard let store = session.environment?.store else { return }
            do {
                guard let item = try await store.item(itemID) else { failed = true; return }
                let pages = try await store.pages(of: itemID)
                // What the sheet offers. The exporter decides again, from the
                // same originals, when the export is made.
                let permissions = (try? await session.environment?.renderer.permissions(for: pages)) ?? .unknown
                loaded = (item, pages, permissions)
            } catch {
                failed = true
            }
        }
    }
    private func close() { if let onClose { onClose() } else { dismiss() } }

}

/// Export, laid out as in the owner's mockup (`ipad-notebook-export.png`):
/// the document, Format tiles, Pages tiles and format options, with the
/// three ways out along the bottom. There is no Export button (owner,
/// 2026-11-13): one tap on a way out does the work. Save opens the save
/// dialog, Copy puts the file on the clipboard, Share opens the share sheet.
struct ExportSheet: View {
    let itemName: String
    let pages: [Page]
    let currentPageID: PageID?
    /// What the authors of these pages allow. A document whose author
    /// switched copying off can only leave as a PDF.
    var permissions = DocumentPermissions.unrestricted
    var initialFormat: ExportFormat? = nil
    var isEmbedded = false
    var onClose: (() -> Void)? = nil

    @Environment(LibrarySession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var options = ExportOptions()
    @State private var pageChoice: PageChoice = .all
    @State private var rangeStart = 1
    @State private var rangeEnd = 1
    /// The files being handed to the system's share UI, while it is up.
    @State private var shareRequest: ShareRequest?
    /// The files reached a share target or the save dialog: a finished
    /// export, which a full-screen ad may follow once the sheet has closed.
    @State private var handedOver = false
    @State private var phase: Phase = .configuring
    /// Adding to Photos: every destination waits until it is done.
    @State private var isSavingToPhotos = false
    @State private var exportTask: Task<Void, Never>?
    @State private var isShowingSaver = false
    @State private var proFeature: ProFeature?
    /// Empty means no password, which is not the same as an empty one.
    @State private var password = ""
    /// What readers of the PDF may do, as switched here. The authors' own
    /// limits are added by the exporter; switches they already turned off
    /// show off and cannot be turned on.
    @State private var readerLimits = DocumentPermissions.unrestricted
    /// The watermark being set up. Forgotten when the sheet closes, and
    /// handed to every export the sheet makes, so Save, Copy and Share
    /// draw the same one.
    @State private var watermarkDraft = WatermarkDraft()
    /// Whether the small PaperTack mark goes on each page: on for a free
    /// user, who meets the paywall on switching it off; off for Pro.
    @State private var includesBrandMark = false
    /// How large the export will be, worked out from the options as they are.
    @State private var sizeEstimate: SizeEstimate = .none
    /// The first chosen page read back from its own export with these options.
    @State private var preview: ExportPreview?
    /// Whether a form's fillable fields survive this export, as the writer decides it.
    @State private var formFate: FormFieldFate = .notApplicable
    /// Fields kept, but the form's own scripts not (PDFKit's rewrite).
    @State private var formScriptsDropped = false

    /// What the fate of a form's fields depends on: the options the export
    /// would use (its marks included), the pages, and whether there is a password.
    struct FormFateRequest: Hashable {
        var options: ExportOptions
        var pages: [PageID]
        var revisions: [Int]
        var password: String?
    }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    enum SizeEstimate: Equatable { case none, working, ready(ExportSizeEstimate) }

    /// Everything the size depends on. A change to any of it — or an export
    /// starting — cancels the estimate under way and starts another.
    struct EstimateRequest: Hashable {
        var options: ExportOptions
        var pages: [PageID]
        var revisions: [Int]
    }

    enum PageChoice: Hashable { case all, current, range }

    /// Where an export goes. Each is its own button: choosing one exports
    /// and hands the file over at once (owner, 2026-11-13). No "More" (the
    /// mockup has one): the share sheet already is "more".
    enum Destination: Hashable { case save, copy, share, photos }

    enum Phase {
        case configuring
        case exporting(ExportProgress)
        case ready(ExportOutput)
        case copied
        /// Added to the photo library, one photo per page.
        case savedToPhotos(Int)
        case failed(String)

        /// Copied or added to Photos: the export reached its destination.
        var handedOver: Bool {
            switch self {
            case .copied, .savedToPhotos: true
            default: false
            }
        }
    }

    var body: some View {
        Group {
            if isEmbedded {
                VStack(alignment: .leading, spacing: 0) {
                    panelHeader
                    form
                    footer
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(EditorChrome.surface)
                }
            } else {
                standalone
            }
        }
        .toolPanelAppearance(isEmbedded: isEmbedded)
        .modifier(lifecycle)
        .proPaywall($proFeature)
        // Entitlements load after launch, and Pro can be bought from this
        // very sheet: the switch follows the answer rather than the one it
        // opened with, so a paying user is never left marked.
        .onChange(of: SubscriptionStore.shared.allows(.removeWatermark)) { _, allowed in
            includesBrandMark = Self.defaultIncludesBrandMark(allowsRemoval: allowed)
        }
    }

    private var standalone: some View {
        #if os(iOS)
        NavigationStack {
            form
                .navigationTitle(L10n.exportTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { close() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(L10n.cancel)
                            .accessibilityIdentifier("export-close")
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    footer
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(EditorChrome.surface)
                }
        }
        #else
        VStack(alignment: .leading, spacing: 0) {
            panelHeader
            form
            footer.padding(16).background(EditorChrome.surface)
        }
        // A bounded sheet avoids content-driven AppKit constraint cycles.
        .frame(minWidth: 460, idealWidth: 540, minHeight: 360, idealHeight: 620, maxHeight: 680)
        #endif
    }

    private var panelHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.arrow.up")
                .font(.app(.title3).weight(.medium))
                .foregroundStyle(EditorChrome.purple)
                .frame(width: 38, height: 38)
                .background(EditorChrome.lavender, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            Text(L10n.exportTitle).font(.app(.headline)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button { close() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(EditorChrome.lavender, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.cancel)
            .accessibilityIdentifier("export-close")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(EditorChrome.surface)
    }

    private func close() { if let onClose { onClose() } else { dismiss() } }

    private var lifecycle: ExportLifecycle {
        ExportLifecycle(onAppear: {
            rangeEnd = pages.count
            if !SubscriptionStore.shared.allows(.textExport) { options.includesRecognizedText = false }
            includesBrandMark = Self.defaultIncludesBrandMark(allowsRemoval: SubscriptionStore.shared.allows(.removeWatermark))
        }, onDisappear: {
            exportTask?.cancel()
            if case .ready(let output) = phase { output.removeTemporaryFiles() }
            // Free version: after the sheet, never over it, the share sheet
            // or the save dialog (`Ads`).
            if handedOver || phase.handedOver { Ads.exportFinished() }
        }, saver: SaveExportedFiles(isPresented: $isShowingSaver, output: readyOutput, format: options.format) {
            handedOver = true
            close()
        })
    }

    private var form: some View {
        formContent.onAppear {
            // Once: choosing another format afterwards must stick.
            if let initialFormat, !appliedInitialFormat { options.format = initialFormat }
            appliedInitialFormat = true
        }
    }

    @State private var appliedInitialFormat = false

    private var formContent: some View {
        Form {
            Section {
                documentRow
            }
            Section {
                // Three tiles at a time, so six formats do not squeeze each
                // other into unreadable slivers on a phone.
                ForEach(Array(Self.formats(offeredFor: permissions).chunked(into: 3).enumerated()), id: \.offset) { _, row in
                    tileRow {
                        ForEach(row, id: \.format) { tile in
                            ChoiceTile(title: tile.title, systemImage: tile.systemImage,
                                       iconColor: tile.iconColor ?? .secondary,
                                       isSelected: options.format == tile.format,
                                       identifier: "export-format-\(tile.format.rawValue)") {
                                options.format = tile.format
                            }
                        }
                    }
                }
            } header: {
                Text(L10n.exportFormat)
            } footer: {
                // Under the tiles rather than in `formatOptions`: a Form
                // Section whose content is empty is dropped whole, footer
                // and all, so a caveat with no controls beside it has to
                // live on a section that has some.
                // Word says what each of its layouts keeps under its own
                // tiles, below; TXT has only the one.
                if options.keepsOnlyWords, options.format != .docx { wordsOnlyNote }
                // Why five formats are missing, said where they would be.
                if !permissions.allowsCopying {
                    Text(L10n.restrictedExportNote)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("export-restricted-note")
                }
            }
            docxLayoutSection
            archivalSection
            passwordSection
            readerLimitsSection
            if options.canCarryWatermark {
                ExportPageMarksSection(marks: $options.pageMarks)
                ExportWatermarkSection(draft: $watermarkDraft, previewPage: selectedPages.first ?? pages.first,
                                       paper: options.format == .pdf ? options.paperSize : .original,
                                       isPDF: options.format == .pdf, includesBrandMark: $includesBrandMark,
                                       canRemoveBrandMark: SubscriptionStore.shared.allows(.removeWatermark),
                                       refuseRemoval: { proFeature = .removeWatermark })
            } else if watermarkDraft.preset != nil {
                // Chosen, then a format with nowhere to draw it: said where
                // the section was, rather than exporting without it in
                // silence. The choice is kept for a format that can.
                Section {
                    Label(L10n.exportWatermarkNotSupported, systemImage: "info.circle")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("export-watermark-unsupported")
                } header: {
                    Text(L10n.exportWatermarkTitle)
                }
            }
            Section(L10n.exportPages) {
                tileRow {
                    ChoiceTile(title: L10n.exportAllPages, subtitle: L10n.pageCount(pages.count),
                               isSelected: pageChoice == .all, identifier: "export-pages-all") { pageChoice = .all }
                    if let currentIndex {
                        ChoiceTile(title: L10n.exportCurrentPage, subtitle: L10n.pageLabel(currentIndex + 1, of: pages.count),
                                   isSelected: pageChoice == .current, identifier: "export-pages-current") { pageChoice = .current }
                    }
                    ChoiceTile(title: L10n.exportRange, subtitle: "\(rangeStart)–\(rangeEnd)",
                               isSelected: pageChoice == .range, identifier: "export-pages-range") { pageChoice = .range }
                }
                if pageChoice == .range {
                    Stepper(value: $rangeStart, in: 1...max(pages.count, 1)) {
                        LabeledContent(L10n.exportFrom, value: rangeStart.formatted())
                    }
                    Stepper(value: $rangeEnd, in: 1...max(pages.count, 1)) {
                        LabeledContent(L10n.exportTo, value: rangeEnd.formatted())
                    }
                }
            }
            formatOptions
            previewSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(EditorChrome.secondaryBackground)
        .tint(Theme.accent)
        .disabled(isBusyOrDone)
        .task(id: formFateRequest) { await decideFormFate(formFateRequest) }
    }

    private var formFateRequest: FormFateRequest? {
        let chosen = selectedPages
        guard rangeIsValid, !chosen.isEmpty else { return nil }
        let options = Self.optionsToExport(options, watermark: watermarkDraft, includesBrandMark: Self.brandMarkToExport(
            switchOn: includesBrandMark, allowsRemoval: SubscriptionStore.shared.allows(.removeWatermark)),
            readerLimits: readerLimits)
        return FormFateRequest(options: options, pages: chosen.map(\.id), revisions: chosen.map(\.revision),
                               password: passwordForExport)
    }

    /// Asks the exporter, by the rules it writes with, whether a form's
    /// fields will still be fillable. Nothing is written.
    private func decideFormFate(_ request: FormFateRequest?) async {
        guard let request, let exporter = session.environment?.exporter else { formFate = .notApplicable; return }
        let chosen = selectedPages
        guard chosen.map(\.id) == request.pages else { return }
        let fate = (try? await exporter.formFieldFate(of: chosen, options: request.options, password: request.password))
            ?? .notApplicable
        let dropped = fate == .kept
            ? ((try? await exporter.formScriptsDropped(of: chosen, options: request.options, password: request.password)) ?? false)
            : false
        if !Task.isCancelled {
            formFate = fate
            formScriptsDropped = dropped
        }
    }

    @ViewBuilder
    private var formFateNote: some View {
        switch formFate {
        case .notApplicable:
            EmptyView()
        case .kept:
            Text(L10n.exportFormFieldsKept)
                .accessibilityIdentifier("export-form-fields")
                .accessibilityValue(Text(verbatim: "kept"))
            if formScriptsDropped {
                Text(L10n.exportFormScriptsDropped)
                    .foregroundStyle(Theme.warning)
                    .accessibilityIdentifier("export-form-scripts")
            }
        case .lost:
            Text(L10n.exportFormFieldsLost)
                .foregroundStyle(Theme.warning)
                .accessibilityIdentifier("export-form-fields")
                .accessibilityValue(Text(verbatim: "lost"))
        }
    }

    private var documentRow: some View {
        HStack(spacing: 12) {
            if let cover = pages.first {
                PageImageView(page: cover, pixelSize: 240)
                    .frame(width: 44, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .shadow(color: Theme.paperShadow, radius: 5, y: 3)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(itemName).font(.app(.headline)).fixedSize(horizontal: false, vertical: true)
                Text(L10n.pageCount(pages.count)).font(.app(.subheadline)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Tiles side by side, or stacked when their labels don't fit (long
    /// French and Spanish labels on a phone).
    private func tileRow(@ViewBuilder _ tiles: () -> some View) -> some View {
        #if os(macOS)
        // ViewThatFits inside a grouped Mac Form enters an AttributeGraph
        // preference cycle when this sheet opens. The desktop sheet has
        // room for one stable row; labels can still wrap within each tile.
        HStack(spacing: 10) { tiles() }
            .fixedSize(horizontal: false, vertical: true)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
        #else
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 12) { tiles() }
            } else {
                ViewThatFits(in: .horizontal) {
                    // Tiles in a row share the tallest one's height.
                    HStack(spacing: 10) { tiles() }
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 8) { tiles() }
                }
            }
        }
        .listRowBackground(Color.clear)
        // Inset from the row's edges: rows clip to large rounded corners,
        // which would cut into the tiles' borders.
        .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8))
        #endif
    }

    /// The password to hand the exporter: **nil when the field is empty**,
    /// which means no password rather than an empty one. The engine refuses
    /// `""`, because written as both the user and the owner password it
    /// produces a file that opens with nothing while the caller believes it
    /// is protected — and an untouched field is the likeliest source of it.
    nonisolated static func passwordToUse(_ typed: String) -> String? {
        typed.isEmpty ? nil : typed
    }

    /// What is wrong with a typed password, or nil when it can be used.
    ///
    /// Checked where it is typed rather than after the export fails: the
    /// writer cannot store anything outside ASCII — measured, not inferred,
    /// since `"été-Ñandú-2026"` was refused as well as `"contraseña-密码-1"` —
    /// and that is a real limitation for French and Spanish readers which
    /// deserves to be named rather than returned as "export failed".
    nonisolated static func passwordProblem(in typed: String, format: ExportFormat) -> ExportError? {
        guard let password = passwordToUse(typed) else { return nil }
        guard format.canCarryPassword else { return .passwordNotSupported }
        guard password.allSatisfy(\.isASCII) else { return .passwordNotRepresentable }
        return nil
    }

    /// Whether only part of this password will actually be honoured.
    ///
    /// Revision 4 reads the first 32 **bytes**. The whole password still
    /// opens the file, so this is not a refusal — but someone typing a long
    /// passphrase believes all of it is protecting them, and it is not.
    nonisolated static func passwordIsTruncated(_ typed: String) -> Bool {
        typed.utf8.count > 32
    }

    /// Every format the engine can write, with how it is offered.
    ///
    /// Data rather than hand-written tiles because three working formats —
    /// TXT, HEIC and DOCX — shipped unreachable behind a list of three that
    /// was never updated. `ExportFormatOfferTests` fails if a format is
    /// missing from here.
    ///
    /// The titles are the formats' own names, so they are not translated and
    /// go through `Text(verbatim:)` inside the tile.
    /// The formats offered for a document with these limits. Where copying
    /// is switched off only a PDF is: it is the one format that can carry the
    /// author's limits out with the pages, and offering the others would be
    /// offering something the exporter refuses.
    nonisolated static func formats(offeredFor permissions: DocumentPermissions)
        -> [(format: ExportFormat, title: String, systemImage: String, iconColor: Color?)] {
        permissions.allowsCopying ? offeredFormats : offeredFormats.filter { $0.format == .pdf }
    }

    nonisolated static let offeredFormats: [(format: ExportFormat, title: String, systemImage: String, iconColor: Color?)] = [
        (.pdf, "PDF", "doc.richtext", .red),
        (.jpeg, "JPEG", "photo", nil),
        (.png, "PNG", "photo.artframe", nil),
        (.heic, "HEIC", "photo.badge.checkmark", nil),
        (.txt, "TXT", "doc.plaintext", nil),
        (.docx, "Word", "doc.text", .blue),
    ]

    private var wordsOnlyNote: some View {
        Text(L10n.exportWordsOnlyNote)
            .font(.app(.caption))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("export-words-only-note")
    }

    /// Word's two layouts, which the brief asks for "clearly named": words
    /// to edit, or pictures of the pages. Each says under the tiles what it
    /// keeps and what it gives up, so the picture layout is never taken for
    /// an editable conversion.
    @ViewBuilder private var docxLayoutSection: some View {
        if options.format == .docx {
            Section {
                tileRow {
                    ChoiceTile(title: L10n.exportDocxLayoutText, subtitle: L10n.exportDocxLayoutTextDetail,
                               isSelected: options.docxLayout == .editableText,
                               identifier: "export-docx-layout-editableText") { options.docxLayout = .editableText }
                    ChoiceTile(title: L10n.exportDocxLayoutImages, subtitle: L10n.exportDocxLayoutImagesDetail,
                               isSelected: options.docxLayout == .pageImages,
                               identifier: "export-docx-layout-pageImages") { options.docxLayout = .pageImages }
                }
            } header: {
                Text(L10n.exportDocxLayout)
            } footer: {
                if options.keepsOnlyWords {
                    wordsOnlyNote
                } else {
                    Text(L10n.exportDocxImagesNote)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("export-docx-images-note")
                }
            }
        }
    }

    /// A password for the exported PDF, and what it cannot be.
    ///
    /// Offered only where it can be kept. The problem is shown as it is
    /// typed rather than after the export fails: the writer stores nothing
    /// outside ASCII, which is a real limitation for anyone whose password
    /// has an accent in it, and finding that out from "export failed" would
    /// send them looking for the wrong thing.
    @ViewBuilder private var passwordSection: some View {
        if options.format.canCarryPassword, !options.archival {
            Section {
                SecureField(L10n.exportPasswordField, text: $password)
                    .accessibilityIdentifier("export-password")
                if let problem = passwordProblem {
                    Text(Self.message(for: problem))
                        .font(.app(.caption))
                        .foregroundStyle(Theme.danger)
                        .accessibilityIdentifier("export-password-problem")
                } else if Self.passwordIsTruncated(password) {
                    Text(L10n.exportPasswordTruncated)
                        .font(.app(.caption))
                        .foregroundStyle(Theme.warning)
                        .accessibilityIdentifier("export-password-truncated")
                }
            } header: {
                Text(L10n.exportPasswordTitle)
            } footer: {
                Text(L10n.exportPasswordFooter)
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// An archival copy (PDF/A-2b), for keeping. Above the password and
    /// limits it hides, so turning it on moves nothing under the finger.
    @ViewBuilder private var archivalSection: some View {
        if options.format == .pdf {
            Section {
                archivalToggle
            } footer: {
                archivalNote
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Offered for a PDF whose author set no limits, since an archival file
    /// cannot keep any.
    private var archivalToggle: some View {
        Toggle(L10n.archivalTitle, isOn: Binding(
            get: { options.archival && !permissions.isRestricted },
            set: { options.archival = $0 }))
            .disabled(permissions.isRestricted)
            .accessibilityIdentifier("export-archival")
    }

    /// What an archival copy keeps and what it does not, or why there is none.
    @ViewBuilder private var archivalNote: some View {
        if permissions.isRestricted {
            Text(L10n.archivalRestricted).accessibilityIdentifier("export-archival-restricted")
        } else if options.archival {
            Text(L10n.archivalNote).accessibilityIdentifier("export-archival-note")
        }
    }

    /// Nothing for an archival copy, whose password field is hidden and
    /// whatever was typed in it unused: it must not hold the export back.
    private var passwordProblem: ExportError? {
        options.archival ? nil : Self.passwordProblem(in: password, format: options.format)
    }

    /// The password the export is made with: none for an archival copy.
    private var passwordForExport: String? {
        options.archival ? nil : Self.passwordToUse(password)
    }

    /// Printing and copying for readers of the PDF. Under the password, with
    /// what they are worth said plainly: an app can ignore them, and only a
    /// password keeps people out.
    @ViewBuilder private var readerLimitsSection: some View {
        if options.format.canCarryPassword, !options.archival {
            Section {
                Toggle(L10n.readerLimitsPrinting, isOn: Binding(
                    get: { readerLimits.allowsPrinting && permissions.allowsPrinting },
                    set: { readerLimits.allowsPrinting = $0 }))
                    .disabled(!permissions.allowsPrinting)
                    .accessibilityIdentifier("export-allow-printing")
                Toggle(L10n.readerLimitsCopying, isOn: Binding(
                    get: { readerLimits.allowsCopying && permissions.allowsCopying },
                    set: { readerLimits.allowsCopying = $0 }))
                    .disabled(!permissions.allowsCopying)
                    .accessibilityIdentifier("export-allow-copying")
            } header: {
                Text(L10n.readerLimitsTitle)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if permissions.isRestricted {
                        Text(L10n.readerLimitsAuthor).accessibilityIdentifier("export-limits-author")
                    }
                    Text(L10n.readerLimitsFooter)
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            }
        }
    }

    /// The options an export is made with: the sheet's, carrying the
    /// watermark being set up when the format can hold one. Save, Copy and
    /// Share all export through here, so all three draw the same mark.
    nonisolated static func optionsToExport(_ options: ExportOptions, watermark draft: WatermarkDraft,
                                            includesBrandMark: Bool, readerLimits: DocumentPermissions = .unrestricted,
                                            on date: Date = Date()) -> ExportOptions {
        var configured = options
        configured.watermark = options.canCarryWatermark ? draft.watermark(on: date) : nil
        configured.attribution = options.canCarryWatermark && includesBrandMark
            ? Watermark.freeExportMark(allowsRemoval: false) : nil
        // Only a PDF carries them; switched off for a PDF and the format then
        // changed, they are not carried into a picture or a text file.
        configured.readerPermissions = options.format.canCarryPassword && !options.archival ? readerLimits : .unrestricted
        // An archival copy is a PDF's alone, and carries no comments.
        configured.archival = options.archival && options.format == .pdf
        if configured.archival { configured.includesComments = false }
        return configured
    }

    /// The Pro feature an export with these options needs, if any. Limits
    /// on readers go with the password: both are a protected PDF.
    nonisolated static func proFeature(for options: ExportOptions, password: String) -> ProFeature? {
        if options.format == .txt || options.format == .docx || (options.format == .pdf && options.includesRecognizedText) {
            return .textExport
        }
        // Its pages' words written out searchable: the text export's.
        if options.format == .pdf, options.archival { return .textExport }
        if options.format == .pdf, !password.isEmpty || options.readerPermissions.isRestricted { return .passwordExport }
        return nil
    }

    /// Where the PaperTack mark switch starts: on for someone who may not
    /// remove it. A build with no products configured lets everyone remove
    /// it, so nothing is marked until the Free/Pro boundary is real.
    nonisolated static func defaultIncludesBrandMark(allowsRemoval: Bool) -> Bool { !allowsRemoval }

    /// Whether this export carries the mark: the switch, checked again
    /// against the entitlement as the export starts, so a subscription that
    /// lapsed while the sheet was open does not export unmarked.
    nonisolated static func brandMarkToExport(switchOn: Bool, allowsRemoval: Bool) -> Bool {
        switchOn || !allowsRemoval
    }

    /// What each refusal means to someone reading it, rather than its name.
    nonisolated static func message(for error: ExportError) -> String {
        switch error {
        case .noTextToExport: L10n.exportNoTextToExport
        case .passwordNotRepresentable: L10n.exportPasswordNotRepresentable
        case .passwordNotSupported: L10n.exportPasswordNotSupported
        case .watermarkNotSupported: L10n.exportWatermarkNotSupported
        case .limitsNotSupported: L10n.readerLimitsNotSupported
        case .emptyPassword: L10n.exportPasswordEmpty
        case .copyingNotAllowed: L10n.restrictedExportRefused
        case .printingNotAllowed: L10n.restrictedPrintRefused
        case .archivalNotPossible: L10n.archivalNotPossible
        case .archivalCheckFailed: L10n.archivalCheckFailed
        case .notEnoughSpace: L10n.exportNoSpace
        case .noPages, .writeFailed, .archiveTooLarge: L10n.exportFailed
        }
    }

    /// Any export failure as a sentence: a refusal says what it is, a full
    /// disk says so, and anything else is the export that could not be done.
    nonisolated static func message(forFailure error: any Error) -> String {
        if let export = error as? ExportError { return message(for: export) }
        return StoreError.isOutOfSpace(error) ? L10n.exportNoSpace : L10n.exportFailed
    }

    @ViewBuilder
    private var formatOptions: some View {
        // Nothing at all for a format that holds only the words: no
        // resolution, no quality, no packaging, because none of them touch
        // it. What is lost is said under the format tiles instead.
        if options.keepsOnlyWords {
            EmptyView()
        } else if options.format == .pdf {
            Section {
                paperSizePicker
                Picker(L10n.imageQuality, selection: $options.pdfImageQuality) {
                    Text(L10n.qualityBest).tag(PDFImageQuality.best)
                    Text(L10n.qualityBalanced).tag(PDFImageQuality.balanced)
                    Text(L10n.qualityCompact).tag(PDFImageQuality.compact)
                }
                .choicePickerStyle()
                // Off unless asked: a comment is private until its author
                // chooses to send it with the file.
                Toggle(L10n.exportComments, isOn: Binding(
                    get: { options.includesComments && !options.archival },
                    set: { options.includesComments = $0 }))
                    .disabled(options.archival)
                    .accessibilityIdentifier("export-comments")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    formFateNote
                    if options.includesComments, !options.archival { Text(L10n.exportCommentsNote) }
                    if options.paperSize != .original { Text(L10n.paperNote) }
                    Text(L10n.exportVectorNote)
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            }
        } else if options.format == .docx {
            // Word page images: each page is a JPEG on a Word page, so the
            // controls are a picture's — and the paper, as for a PDF. No
            // packaging: it is one Word file however many pages.
            Section {
                paperSizePicker
                resolutionPicker
                LabeledContent(L10n.jpegQuality) {
                    Slider(value: $options.jpegQuality, in: 0.3...1)
                        .frame(minWidth: 160)
                }
            } footer: {
                if options.paperSize != .original {
                    Text(L10n.paperNote).font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
        } else {
            Section {
                resolutionPicker
                if options.format == .jpeg {
                    LabeledContent(L10n.jpegQuality) {
                        Slider(value: $options.jpegQuality, in: 0.3...1)
                            .frame(minWidth: 160)
                    }
                }
                if selectedPages.count > 1 {
                    Picker(L10n.multiplePages, selection: $options.packaging) {
                        Text(L10n.packagingZip).tag(ImagePackaging.zip)
                        Text(L10n.packagingSeparate).tag(ImagePackaging.separateFiles)
                    }
                    .choicePickerStyle()
                }
            }
        }
    }

    private var paperSizePicker: some View {
        Picker(L10n.paperSize, selection: $options.paperSize) {
            Text(L10n.paperOriginal).tag(PaperSize.original)
            Text(L10n.paperLetter).tag(PaperSize.usLetter)
            Text(L10n.paperA4).tag(PaperSize.a4)
        }
        .choicePickerStyle()
    }

    private var resolutionPicker: some View {
        Picker(L10n.resolution, selection: $options.imageDPI) {
            ForEach(ExportOptions.imageDPIChoices, id: \.self) { Text(L10n.dpi($0)).tag($0) }
        }
        .choicePickerStyle()
    }

    /// What the sheet says, then the three ways out. Each action exports
    /// with the options above and hands the file over in the same tap; there
    /// is no separate Export button and no second Share or Save to press.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            status
            if showsActions { actions }
        }
        .task(id: estimateRequest) { await estimateSize(estimateRequest) }
    }

    /// What to estimate, or nil when there is nothing to: no pages, a range
    /// that does not hold, a watermark that cannot export, or an export
    /// already under way (which would compete with it for the same pages).
    private var estimateRequest: EstimateRequest? {
        guard case .configuring = phase, rangeIsValid, watermarkProblem == nil else { return nil }
        let chosen = selectedPages
        guard !chosen.isEmpty else { return nil }
        // The options the export itself would use, the PaperTack mark included.
        let options = Self.optionsToExport(options, watermark: watermarkDraft, includesBrandMark: Self.brandMarkToExport(
            switchOn: includesBrandMark, allowsRemoval: SubscriptionStore.shared.allows(.removeWatermark)))
        return EstimateRequest(options: options, pages: chosen.map(\.id), revisions: chosen.map(\.revision))
    }

    /// Exports a few of the chosen pages, after a pause so a slider being
    /// dragged does not start one per step: says how large the whole will be,
    /// and shows the first chosen page read back from its own export. A
    /// refusal shows neither: the export itself explains it.
    private func estimateSize(_ request: EstimateRequest?) async {
        sizeEstimate = .none
        preview = nil
        guard let request, let exporter = session.environment?.exporter else { return }
        do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        let chosen = selectedPages
        guard chosen.map(\.id) == request.pages else { return }
        sizeEstimate = .working
        do {
            let sample = try await exporter.sample(itemName: itemName, pages: chosen, options: request.options)
            defer { sample.firstPage.removeTemporaryFiles() }
            guard !Task.isCancelled else { return }
            preview = ExportPreview.read(sample.firstPage)
            sizeEstimate = .ready(sample.size)
        } catch {
            if !Task.isCancelled { sizeEstimate = .none }
        }
    }

    /// The first chosen page as it will be exported, under the options.
    @ViewBuilder
    private var previewSection: some View {
        if case .configuring = phase, sizeEstimate != .none, let first = selectedPages.first,
           let number = pages.firstIndex(where: { $0.id == first.id }).map({ $0 + 1 }) {
            Section {
                previewContent
            } header: {
                Text(L10n.exportPreviewTitle)
            } footer: {
                Text(L10n.exportPreviewCaption(number)).font(.app(.caption)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch preview {
        case .picture(let image):
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 260)
                .shadow(color: Theme.paperShadow, radius: 4, y: 2)
                .padding(.vertical, 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.exportPreviewTitle)
                // The picture's own shape, so a test can see the paper size.
                .accessibilityValue(Text(verbatim: "\(image.width)×\(image.height)"))
                .accessibilityIdentifier("export-preview")
        case .words(let words):
            Text(verbatim: words.isEmpty ? L10n.exportPreviewNoWords : words)
                .font(.app(.caption).monospaced())
                .foregroundStyle(words.isEmpty ? .secondary : .primary)
                .lineLimit(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("export-preview")
        case nil:
            Text(L10n.exportPreviewWorking)
                .font(.app(.caption)).foregroundStyle(.secondary)
                .accessibilityIdentifier("export-preview-working")
        }
    }

    @ViewBuilder
    private var sizeRow: some View {
        switch sizeEstimate {
        case .none:
            EmptyView()
        case .working:
            Text(L10n.exportSizeWorking)
                .font(.app(.caption)).foregroundStyle(.secondary)
                .accessibilityIdentifier("export-size-estimate")
        case .ready(let estimate):
            let size = ByteCountFormatter.string(fromByteCount: estimate.byteCount, countStyle: .file)
            Text(estimate.isExact ? L10n.exportSizeExact(size) : L10n.exportSizeAbout(size))
                .font(.app(.caption)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("export-size-estimate")
        }
    }

    @ViewBuilder
    private var status: some View {
        switch phase {
        case .configuring:
            sizeRow
            if !rangeIsValid {
                Text(L10n.exportInvalidRange).font(.app(.caption)).foregroundStyle(Theme.danger)
            }
            if producesArchive {
                Text(L10n.exportCopyUnavailable).font(.app(.caption)).foregroundStyle(.secondary)
                #if os(iOS)
                if writesPictures {
                    Text(L10n.photosArchive).font(.app(.caption)).foregroundStyle(.secondary)
                        .accessibilityIdentifier("export-photos-archive")
                }
                #endif
            }
        case .exporting(let progress):
            HStack {
                ProgressView(value: progress.fraction) {
                    Text(L10n.exportProgress(min(progress.completedPages + 1, progress.totalPages), progress.totalPages))
                        .font(.app(.caption))
                }
                Button(L10n.cancel, role: .cancel) {
                    exportTask?.cancel()
                    phase = .configuring
                }
            }
        case .ready(let output):
            // Also where a closed save dialog or share sheet lands: the files
            // are kept, so the same three buttons work without exporting again.
            Text(L10n.exportReady(ByteCountFormatter.string(fromByteCount: output.totalByteCount, countStyle: .file)))
                .font(.app(.callout))
                .accessibilityIdentifier("export-ready")
        case .copied:
            HStack {
                Label(L10n.exportCopied, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                    .accessibilityIdentifier("export-copied")
                Spacer()
                Button(L10n.done) { close() }
                    .keyboardShortcut(.defaultAction)
            }
        case .savedToPhotos(let count):
            HStack {
                Label(L10n.photosAdded, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                    .accessibilityIdentifier("export-saved-photos")
                    .accessibilityValue(String(count))
                Spacer()
                Button(L10n.done) { close() }
                    .keyboardShortcut(.defaultAction)
            }
        case .failed(let message):
            HStack {
                Text(message).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export-failed")
                Spacer()
                Button(L10n.done) { close() }
            }
        }
    }

    /// The actions stay on screen while an export is made and handed over,
    /// so the share sheet keeps the Share button to point at.
    private var showsActions: Bool {
        switch phase {
        case .configuring, .exporting, .ready: true
        case .copied, .savedToPhotos, .failed: false
        }
    }

    private var actionsEnabled: Bool {
        guard !isSavingToPhotos else { return false }
        switch phase {
        case .configuring: return canExport
        case .ready: return true
        default: return false
        }
    }

    @ViewBuilder
    private var actions: some View {
        #if os(iOS)
        HStack(spacing: 10) {
            actionButton(L10n.exportToFiles, systemImage: "folder", enabled: actionsEnabled,
                         identifier: "export-destination-save") { perform(.save) }
            actionButton(L10n.exportCopy, systemImage: "doc.on.doc", enabled: actionsEnabled && !producesArchive,
                         identifier: "export-destination-copy") { perform(.copy) }
            actionButton(L10n.exportShareTile, systemImage: "square.and.arrow.up", enabled: actionsEnabled,
                         identifier: "export-destination-share") { perform(.share) }
                .background(SystemSharePresenter(request: $shareRequest, finished: shareFinished))
            // Pictures only, one per page: a ZIP or a PDF is not a photo.
            if writesPictures {
                actionButton(L10n.photosDestination, systemImage: "photo.on.rectangle",
                             enabled: actionsEnabled && !producesArchive,
                             identifier: "export-destination-photos") { perform(.photos) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.exportDestination)
        #else
        Group {
            if isEmbedded {
                VStack(spacing: 10) {
                    Button { perform(.copy) } label: {
                        Label(L10n.exportCopy, systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!actionsEnabled || producesArchive)
                    .accessibilityIdentifier("export-destination-copy")
                    Button { perform(.share) } label: {
                        Label(L10n.exportShareTile, systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!actionsEnabled)
                    .background(SystemSharePresenter(request: $shareRequest, finished: shareFinished))
                    .accessibilityIdentifier("export-destination-share")
                    Button { perform(.save) } label: {
                        Label(L10n.exportToDisk, systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!actionsEnabled)
                    .accessibilityIdentifier("export-destination-save")
                }
                .controlSize(.large)
                .frame(maxWidth: .infinity)
            } else {
                HStack {
                    Spacer()
                    if case .configuring = phase {
                        Button(L10n.cancel, role: .cancel) { close() }
                            .keyboardShortcut(.cancelAction)
                    }
                    Button(L10n.exportCopy) { perform(.copy) }
                        .disabled(!actionsEnabled || producesArchive)
                        .accessibilityIdentifier("export-destination-copy")
                    Button(L10n.exportShareTile) { perform(.share) }
                        .disabled(!actionsEnabled)
                        .background(SystemSharePresenter(request: $shareRequest, finished: shareFinished))
                        .accessibilityIdentifier("export-destination-share")
                    // Return saves, as the Export button it replaces did.
                    Button(L10n.exportToDisk) { perform(.save) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!actionsEnabled)
                        .accessibilityIdentifier("export-destination-save")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.exportDestination)
        #endif
    }

    #if os(iOS)
    /// Icon over name, the height of the Export button it replaces.
    private func actionButton(_ title: String, systemImage: String, enabled: Bool, identifier: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.title3)
                Text(title).font(.app(.caption).weight(.semibold))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }
    #endif

    /// Exports with the options above and hands the result over; once an
    /// export is made, hands that one over again rather than redoing it.
    private func perform(_ target: Destination) {
        guard case .ready(let output) = phase else { startExport(to: target); return }
        switch target {
        case .save: isShowingSaver = true
        case .share: shareRequest = ShareRequest(files: output.files)
        case .copy:
            do {
                try Clipboard.write(files: output.files)
                output.removeTemporaryFiles()
                phase = .copied
            } catch {
                phase = .failed(L10n.exportFailed)
            }
        case .photos:
            saveToPhotos(output)
        }
    }

    /// JPEG, PNG or HEIC: what the photo library takes.
    private var writesPictures: Bool { [.jpeg, .png, .heic].contains(options.format) }

    /// Adds the export's pictures to Photos, asking for add-only access the
    /// first time. The files are temporary whatever the outcome: Photos keeps
    /// its own copies, and a refusal says why and how to allow it.
    private func saveToPhotos(_ output: ExportOutput) {
        #if os(iOS)
        guard !isSavingToPhotos else { return }
        isSavingToPhotos = true
        phase = .ready(output)
        Task {
            let result = await SaveToPhotos.save(output.files, to: DevicePhotoLibrary())
            isSavingToPhotos = false
            output.removeTemporaryFiles()
            switch result {
            case .saved(let count): phase = .savedToPhotos(count)
            case .denied: phase = .failed(L10n.photosDenied)
            case .nothingToSave, .failed: phase = .failed(L10n.photosFailed)
            }
        }
        #endif
    }

    /// A share target has the files: the sheet's work is done. Closed without
    /// one, the export stays ready for another try.
    private func shareFinished(_ shared: Bool) {
        if shared { handedOver = true; close() }
    }

    private var isBusyOrDone: Bool {
        if case .configuring = phase { return false }
        return true
    }

    private var readyOutput: ExportOutput? {
        if case .ready(let output) = phase { return output }
        return nil
    }

    private var currentIndex: Int? {
        currentPageID.flatMap { id in pages.firstIndex { $0.id == id } }
    }

    /// Nothing is exported while the sheet is showing a reason it cannot be.
    private var canExport: Bool { rangeIsValid && passwordProblem == nil && watermarkProblem == nil }

    /// A watermark chosen with nothing to draw: said in the section, and
    /// nothing exported until it is fixed or None is chosen.
    private var watermarkProblem: String? { options.canCarryWatermark ? watermarkDraft.problem : nil }

    private var rangeIsValid: Bool {
        pageChoice != .range || (1...pages.count).contains(rangeStart) && (rangeStart...pages.count).contains(rangeEnd)
    }

    /// Several image pages packed as one ZIP, which the clipboard can't
    /// usefully hold. The engine's rule rather than a guess: this used to
    /// treat any non-PDF of several pages as a ZIP, and so refused Copy for a
    /// multi-page TXT or Word file, which is one file.
    private var producesArchive: Bool {
        options.writesArchive(pageCount: selectedPages.count)
    }

    /// Selected pages in document order.
    private var selectedPages: [Page] {
        switch pageChoice {
        case .all:
            return pages
        case .current:
            return pages.filter { $0.id == currentPageID }
        case .range:
            guard rangeIsValid else { return [] }
            return Array(pages[(rangeStart - 1)...(rangeEnd - 1)])
        }
    }

    private func startExport(to target: Destination) {
        let options = Self.optionsToExport(options, watermark: watermarkDraft, includesBrandMark: Self.brandMarkToExport(
            switchOn: includesBrandMark, allowsRemoval: SubscriptionStore.shared.allows(.removeWatermark)),
            readerLimits: readerLimits)
        if let needed = Self.proFeature(for: options, password: password), !SubscriptionStore.shared.allows(needed) {
            proFeature = needed
            return
        }
        guard let exporter = session.environment?.exporter else { return }
        let selection = selectedPages
        let name = itemName
        let password = passwordForExport
        phase = .exporting(ExportProgress(completedPages: 0, totalPages: selection.count))
        exportTask = Task {
            do {
                let output = try await exporter.export(itemName: name, pages: selection, options: options,
                                                       password: password) { progress in
                    Task { @MainActor in
                        if case .exporting = phase { phase = .exporting(progress) }
                    }
                }
                if Task.isCancelled {
                    output.removeTemporaryFiles()
                    return
                }
                switch target {
                case .save:
                    phase = .ready(output)
                    isShowingSaver = true
                case .share:
                    phase = .ready(output)
                    shareRequest = ShareRequest(files: output.files)
                case .copy:
                    try Clipboard.write(files: output.files)
                    output.removeTemporaryFiles()
                    phase = .copied
                case .photos:
                    saveToPhotos(output)
                }
            } catch is CancellationError {
                phase = .configuring
            } catch let error as ExportError {
                // Each refusal says what it is. "Export failed" on a
                // document of scanned pages nobody has recognised yet, or on
                // a password with an accent in it, sends someone looking for
                // a bug that is not there.
                phase = .failed(Self.message(for: error))
            } catch {
                phase = .failed(Self.message(forFailure: error))
            }
        }
    }
}

private extension Array {
    /// Fixed-size groups, for laying tiles out a row at a time.
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

/// One choice in a row of tiles: an optional icon, a title and an optional
/// detail line; the selected tile has an accent border and a checkmark.
/// Its own button style keeps each tile's tap separate inside a Form row.
struct ChoiceTile: View {
    /// Already localized (format names are the same in every language).
    let title: String
    var subtitle: String?
    var systemImage: String?
    /// A template image drawn in place of `systemImage`, such as the app's
    /// own mark, which no SF Symbol stands in for.
    var image: Image?
    var iconColor: Color = .secondary
    let isSelected: Bool
    var isEnabled = true
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                if let image {
                    image
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 26)
                        .foregroundStyle(iconColor)
                        .accessibilityHidden(true)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.app(.title2))
                        .foregroundStyle(iconColor)
                }
                Text(title)
                    .font(.app(.subheadline).weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 68, maxHeight: .infinity)
        }
        .buttonStyle(ChoiceTileStyle(isSelected: isSelected))
        .disabled(!isEnabled)
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.app(.body))
                    .foregroundStyle(.white, Theme.accent)
                    .offset(x: 6, y: -6)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct ChoiceTileStyle: ButtonStyle {
    let isSelected: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.primary)
            .background(isSelected ? EditorChrome.lavender : EditorChrome.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isSelected ? Theme.accent.opacity(0.55) : Theme.separator, lineWidth: 1)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Appear/disappear handling and the save dialog, shared by the iOS and
/// Mac layouts of the sheet.
private struct ExportLifecycle: ViewModifier {
    let onAppear: () -> Void
    let onDisappear: () -> Void
    let saver: SaveExportedFiles

    func body(content: Content) -> some View {
        content
            .onAppear(perform: onAppear)
        .onDisappear(perform: onDisappear)
            .modifier(saver)
    }
}

private extension View {
    /// Settings-style option rows on iOS, where pop-up menus truncate long
    /// French and Spanish values next to their labels; pop-up menus on Mac.
    @ViewBuilder
    func choicePickerStyle() -> some View {
        #if os(iOS)
        pickerStyle(.inline)
        #else
        pickerStyle(.menu)
        #endif
    }
}

/// Presents the system save panel (Mac) or document picker (iOS) for the
/// exported files.
struct SaveExportedFiles: ViewModifier {
    @Binding var isPresented: Bool
    let output: ExportOutput?
    let format: ExportFormat
    let onSaved: () -> Void

    func body(content: Content) -> some View {
        let files = output?.files ?? []
        let type = files.first.map(Self.contentType(for:)) ?? .data
        if files.count > 1 {
            content.fileExporter(isPresented: $isPresented, documents: files.map(ExportedFile.init), contentType: type) { result in
                if case .success = result { onSaved() }
            }
        } else {
            content.fileExporter(isPresented: $isPresented, document: files.first.map(ExportedFile.init), contentType: type,
                                 defaultFilename: files.first?.lastPathComponent) { result in
                if case .success = result { onSaved() }
            }
        }
    }

    static func contentType(for url: URL) -> UTType {
        UTType(filenameExtension: url.pathExtension) ?? .data
    }
}

/// Hands an already-written temporary file to the system save UI.
struct ExportedFile: FileDocument {
    static let readableContentTypes: [UTType] = []
    // This wrapper copies existing bytes; it never converts formats. Every
    // caller supplies the actual type. Advertising a limited format list makes
    // the Mac save panel silently select PDF for an arbitrary file (e.g. TXT).
    static let writableContentTypes: [UTType] = [.data]
    let url: URL

    init(url: URL) {
        self.url = url
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: url, options: .immediate)
    }
}
