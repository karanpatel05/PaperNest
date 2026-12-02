import ImageIO
import PaperTackCore
import PaperTackRender
import SwiftUI

/// Acrobat's Find Text & Redact: words, a phrase, email addresses or phone
/// numbers found on every page; the pages chosen (each can be previewed
/// exactly as it will be written); then, after one more question, redacted
/// with the one-page engine. Nothing is written before that.
struct FindRedactSheet: View {
    let document: DocumentModel
    let undoManager: UndoManager?

    @Environment(\.dismiss) private var dismiss
    @State private var model: FindRedactModel
    @State private var isConfirming = false
    @State private var syncIsOn = false

    init(document: DocumentModel, undoManager: UndoManager?) {
        self.document = document
        self.undoManager = undoManager
        _model = State(initialValue: FindRedactModel(document: document))
    }

    private var restricted: Bool { document.permissions.isRestricted }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                switch model.phase {
                case .applying(let done, let total):
                    Section { progress(L10n.findRedactApplying(min(done + 1, total), total)) }
                case .finished(let redacted, let shared):
                    finished(redacted: redacted, shared: shared)
                case .failed(let message):
                    Section {
                        Text(message).foregroundStyle(Theme.danger).accessibilityIdentifier("find-redact-failed")
                    }
                default:
                    findSection
                    resultsSections
                }
            }
            .formStyle(.grouped)
            // Five patterns above them can leave the results below the fold
            // (the iPad's sheet): a search ends with them in view.
            .onChange(of: model.phase) { _, phase in
                guard phase == .results else { return }
                withAnimation { proxy.scrollTo(Self.resultsID, anchor: .top) }
            }
            }
            .navigationTitle(L10n.findRedactTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done) { dismiss() }
                        .disabled(isApplying)
                        .accessibilityIdentifier("find-redact-done")
                }
            }
            .confirmationDialog(L10n.findRedactConfirmTitle(model.chosen.count), isPresented: $isConfirming,
                                titleVisibility: .visible) {
                Button(L10n.findRedactConfirm, role: .destructive) {
                    Task { await model.apply(undoManager: undoManager) }
                }
                Button(L10n.cancel, role: .cancel) {}
            } message: {
                Text(L10n.redactWarningUndo)
            }
        }
        .interactiveDismissDisabled(isApplying)
        .task { syncIsOn = (try? await document.session.environment?.store.syncIsEnabled()) ?? false }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    private var isApplying: Bool {
        if case .applying = model.phase { return true }
        return false
    }

    // MARK: Finding

    @ViewBuilder private var findSection: some View {
        if restricted {
            Section {
                Text(L10n.redactRestricted).foregroundStyle(Theme.warning)
                    .accessibilityIdentifier("find-redact-restricted")
            }
        }
        Section {
            TextField(L10n.findRedactQuery, text: $model.query)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit { Task { await model.search() } }
                .accessibilityIdentifier("find-redact-query")
            Toggle(L10n.findMatchCase, isOn: $model.matchCase).accessibilityIdentifier("find-redact-match-case")
            Toggle(L10n.findWholeWords, isOn: $model.wholeWords).accessibilityIdentifier("find-redact-whole-words")
        }
        Section(L10n.findRedactPatterns) {
            ForEach(RedactionPattern.allCases) { pattern in
                Toggle(pattern.title, isOn: Binding(
                    get: { model.patterns.contains(pattern) },
                    set: { on in if on { model.patterns.insert(pattern) } else { model.patterns.remove(pattern) } }))
                    .accessibilityIdentifier("find-redact-pattern-\(pattern.rawValue)")
            }
        }
        Section {
            if case .searching(let done, let total) = model.phase {
                progress(L10n.findRedactSearching(min(done + 1, total), total))
            } else {
                Button(L10n.findRedactSearch) { Task { await model.search() } }
                    .disabled(!model.canSearch || restricted)
                    .accessibilityIdentifier("find-redact-search")
            }
        }
    }

    /// What a search scrolls to when it ends.
    private static let resultsID = "find-redact-results"

    @ViewBuilder private var resultsSections: some View {
        if model.phase == .results {
            if model.noText {
                Section {
                    Text(L10n.findRedactNoText).accessibilityIdentifier("find-redact-no-text")
                }
                .id(Self.resultsID)
            } else if model.results.isEmpty {
                Section {
                    Text(L10n.findRedactNone).accessibilityIdentifier("find-redact-none")
                }
                .id(Self.resultsID)
            } else {
                Section {
                    ForEach($model.results) { $result in
                        pageRow($result)
                    }
                } header: {
                    Text(L10n.findRedactSummary(model.matchCount, model.results.count))
                        .accessibilityIdentifier("find-redact-summary")
                }
                .id(Self.resultsID)
                Section {
                    Toggle(L10n.findRedactMarks, isOn: $model.removeMarks).accessibilityIdentifier("find-redact-marks")
                    Button(role: .destructive) { isConfirming = true } label: {
                        Text(L10n.findRedactApply(model.chosen.count))
                    }
                    .disabled(model.chosen.isEmpty || restricted)
                    .accessibilityIdentifier("find-redact-apply")
                } footer: {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(L10n.redactWarningFlatten)
                        Text(L10n.redactWarningWholePage)
                        if !model.removeMarks { Text(L10n.redactMarksStay) }
                        if model.keepsOriginalInLibrary {
                            Text(L10n.redactShared).foregroundStyle(Theme.warning)
                                .accessibilityIdentifier("find-redact-shared-warning")
                        }
                        if syncIsOn { Text(L10n.redactSync) }
                        Text(L10n.redactWarningUndo).fontWeight(.semibold)
                    }
                }
            }
        }
    }

    /// A page's two rows: whether it is redacted, and its preview. Two rows,
    /// not one: a Form makes a row holding a link into a single link, and
    /// the switch in it could no longer be reached on its own.
    @ViewBuilder
    private func pageRow(_ result: Binding<FindRedactModel.PageResult>) -> some View {
        let value = result.wrappedValue
        Toggle(isOn: result.isChosen) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(L10n.findRedactPage(value.number)).font(.app(.body))
                Text(verbatim: value.matches.map(\.text).prefix(3).joined(separator: " · "))
                    .font(.app(.footnote)).foregroundStyle(Theme.secondaryText).lineLimit(2)
                Text(L10n.findRedactPageMatches(value.matches.count))
                    .font(.app(.caption)).foregroundStyle(Theme.secondaryText)
            }
        }
        .accessibilityIdentifier("find-redact-page-\(value.number)")
        NavigationLink {
            FindRedactPreview(model: model, result: value)
        } label: {
            Text(L10n.findRedactPreview).font(.app(.footnote))
        }
        .accessibilityIdentifier("find-redact-preview-\(value.number)")
    }

    // MARK: States

    private func progress(_ text: String) -> some View {
        HStack(spacing: Theme.Space.sm) {
            ProgressView()
            Text(text)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("find-redact-progress")
    }

    @ViewBuilder private func finished(redacted: Int, shared: Int) -> some View {
        Section {
            Label(L10n.findRedactDone(redacted), systemImage: "checkmark.seal")
                .accessibilityIdentifier("find-redact-finished")
            if shared > 0 {
                Text(L10n.redactDoneShared).foregroundStyle(Theme.warning)
                    .accessibilityIdentifier("find-redact-shared")
            }
        }
    }
}

/// One page exactly as Find & Redact would write it: the engine's own drawing,
/// shown through the page's geometry as the Redact screen shows it.
private struct FindRedactPreview: View {
    let model: FindRedactModel
    let result: FindRedactModel.PageResult
    @State private var picture: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let picture {
                let page = result.page
                let pageSize = page.geometry.pageSize
                Canvas { context, size in
                    let scale = min(size.width / pageSize.width, size.height / pageSize.height)
                    context.translateBy(x: (size.width - pageSize.width * scale) / 2, y: (size.height - pageSize.height * scale) / 2)
                    context.scaleBy(x: scale, y: scale)
                    context.clip(to: Path(CGRect(origin: .zero, size: pageSize)))
                    context.concatenate(page.geometry.sourceToPage)
                    context.draw(Image(decorative: picture, scale: 1), in: CGRect(origin: .zero, size: page.geometry.sourceSize))
                }
                .aspectRatio(pageSize.width / max(pageSize.height, 1), contentMode: .fit)
                .background(Color.white)
                .shadow(color: Theme.paperShadow, radius: 3, y: 1)
                .padding(Theme.Space.md)
                .accessibilityElement()
                .accessibilityLabel(L10n.redactPreviewLabel)
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier("find-redact-preview-image")
            } else if failed {
                Text(L10n.findRedactFailed).padding(Theme.Space.md)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(L10n.findRedactPage(result.number))
        .task {
            let png = await model.preview(result)
            picture = png.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            failed = picture == nil
        }
    }
}
