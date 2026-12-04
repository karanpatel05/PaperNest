import PaperTackCore
import PaperTackExport
import PaperTackStore
import PhotosUI
import SwiftUI

/// An open document. Mac and iPad show a page strip beside the page; iPhone
/// (compact width) shows the page full width with a thumbnail scroller
/// below and page actions in the bottom toolbar.
struct DocumentView: View {
    private let retainedState: DocumentEditorState?
    private let workspaceHeader: AnyView?
    @State private var model: DocumentModel
    /// Runs "Add Pages" imports, including password prompts and errors.
    @State private var importModel: LibraryModel
    @Environment(\.undoManager) private var nativeUndoManager
    private var undoManager: UndoManager? { retainedState?.undoManager ?? nativeUndoManager }
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var isShowingExport = false
    @State private var isShowingRecordings = false
    @State private var isShowingProperties = false
    @State private var isShowingFlashcards = false
    @State private var isShowingPDFTools = false
    /// Document Tools → Measure: taps on the page being read place points.
    @State private var isMeasuring = false
    @State private var isShowingDisplaySettings = false
    /// Bumped to ask the page viewer to fit the page's width to the window.
    @State private var fitWidthRequest = 0
    @State private var isAppendingNotebookPage = false
    @State private var inspectorTool: InspectorTool?
    @State private var signatureDrafts: [PageID: SignatureDraft] = [:]
    @State private var formSession: PDFFormSession?
    @State private var pageToolBusy = false

    private enum InspectorTool { case signature(Page), form, pages, ocr }
    @State private var isShowingOCR = false
    @State private var stampPage: Page?
    @State private var textStampPage: Page?
    @State private var shapePage: Page?
    @State private var commentsPage: Page?
    @State private var signaturePage: Page?
    @State private var isShowingPDFForm = false
    /// Why the file picker was opened. Kept apart from the presented flag:
    /// SwiftUI clears the flag when the picker closes, before calling the
    /// completion, so a purpose stored in the flag would already be gone
    /// (that turned a replace into an add).
    @State private var filePurpose: PageSourcePurpose = .add
    @State private var isShowingFilePicker = false
    #if os(iOS)
    /// Why the document camera is open.
    @State private var cameraPurpose: PageSourcePurpose?
    @State private var photoCameraPage: Page?
    #endif
    @State private var isShowingAdjustments = false
    @State private var isShowingPageOrganizer = false
    @State private var isShowingOutline = false
    /// Hide Toolbars: the page alone, until the corner button or Escape.
    @State private var isHidingChrome = false
    /// The files attached inside this document's PDFs.
    @State private var isShowingAttachments = false
    @State private var isShowingLayers = false
    /// The tool in hand before the one in hand now, for Apple Pencil's
    /// "switch to the last tool" and back from the eraser.
    @State private var previousTool: EditorTool?
    /// The palette a squeeze of Apple Pencil Pro brings up, while it is up.
    @State private var pencilPalette: PencilPaletteRequest?
    /// Your own stickers, for the Stickers panel.
    @State private var stickerShelf: StickerShelf
    /// The digital signatures in this document's PDFs, checked.
    @State private var isShowingSignatures = false
    /// The blanks of a form printed flat, outlined to be filled in.
    @State private var isFillingFields = false
    @State private var commandContext: DocumentCommandContext?
    @State private var editingOwner = UUID()
    @State private var textSession: InlineTextSession
    @Environment(DocumentEditingGuard.self) private var editingGuard
    /// Back. Not SwiftUI's `dismiss`: see `CloseDocumentAction`.
    private let closeEditor: CloseDocumentAction
    @Environment(\.scenePhase) private var scenePhase
    @State private var inkTool: MacMarkupTool = .pen
    @State private var lassoSelectAllRequest = 0
    @State private var didChooseInitialTool = false
    /// Every tool's settings: one set for the whole app, saved as it changes,
    /// so the pen in hand in one document is the pen in hand in the next.
    @State private var toolSettings = EditorToolSettingsStore.shared
    /// The tool whose settings panel is open, if any.
    @State private var openToolPanel: EditorTool?
    @State private var isShowingImagePicker = false
    @State private var isShowingPhotoPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoTargetPage: Page?
    @State private var isLoadingPhoto = false
    @State private var isShowingCrop = false
    /// The Redact screen, for the page on screen.
    @State private var isShowingRedact = false
    @State private var isShowingFindRedact = false
    /// Comparing this document with another.
    @State private var isShowingCompare = false
    #if os(iOS)
    /// The presentation running, full screen, if any.
    @State private var presentation: PresentationRequest?
    /// The speaker note being written, if any.
    @State private var speakerNoteDraft: SpeakerNoteRequest?
    #endif
    /// Reading a receipt's, card's or invoice's details off the page.
    @State private var isShowingDetails = false
    /// Blank and repeated pages, offered for removal.
    @State private var isShowingCleanup = false
    /// Saving the page as a template: asking for its name.
    @State private var isNamingTemplate = false
    @State private var templateName = ""
    @State private var renamingTemplate: SavedPageTemplate?
    @State private var templateRename = ""
    /// Deleting a template is not undoable, so it is asked first.
    @State private var deletingTemplate: SavedPageTemplate?
    @State private var annotationPage: Page?
    /// Which mark the recognised-text sheet opens on.
    @State private var annotationStyle: TextMarkupStyle = .highlight
    @State private var isShowingCompress = false
    /// Opens the export sheet with Word chosen.
    @State private var exportFormat: ExportFormat?
    @State private var splitCount: Int?
    @State private var managedMarkupPage: Page?
    @State private var notebookPageRequest: NotebookPageRequest?
    /// iPhone: the strip of filter previews above the tools.
    @State private var isShowingFilterStrip = false
    @State private var isRenaming = false
    /// Counts Read Only choices, so a later one wins (`setReadOnly`).
    @State private var readOnlyChoice = 0
    /// iPad: the PencilKit ink layer is over the page (pass 7).
    @State private var isMarkingUp = false
    @State private var isFingerDrawing = false
    /// The reading view, while it is open.
    @State private var readingViewRequest: ReadingViewRequest?
    /// The zoom window for handwriting (iOS): a magnified strip along the foot.
    @State private var isShowingZoomWindow = false
    @State private var renameText = ""
    @State private var zoom: CGFloat = 1
    /// Find in document: the bar under the toolbar and the hits over the page.
    @State private var find = DocumentFind()
    /// The words selected on the page being read.
    @State private var textSelection = PageTextSelectionModel()
    @State private var isShowingGoToPage = false
    @State private var goToPageText = ""
    /// Print: makes the PDF and shows the system's print panel.
    @State private var printer = DocumentPrinter()
    /// Read aloud: says the document from the page being read, lighting each word.
    @State private var readAloud = ReadAloud()
    /// Night mode: pages shown light on dark. A preference, not part of the document.
    @AppStorage(NightMode.storageKey) private var isNightMode = false
    /// Two-page view: a document a spread at a time where there is room. A preference too.
    @AppStorage(TwoPageView.storageKey) private var isTwoPages = false
    @AppStorage(TwoPageView.coverKey) private var isCoverAlone = false
    /// The reader's bookmarks in this document.
    @State private var bookmarks = ReaderBookmarks()

    init(itemID: ItemID, session: LibrarySession, closeEditor: CloseDocumentAction,
         retainedState: DocumentEditorState? = nil, workspaceHeader: AnyView? = nil) {
        self.closeEditor = closeEditor
        self.workspaceHeader = workspaceHeader
        self.retainedState = retainedState
        _ = DocumentUtilitiesStorage.freshStartForThrowawayLibrary
        let document = retainedState?.model ?? DocumentModel(itemID: itemID, session: session)
        _zoom = State(initialValue: retainedState?.zoom ?? 1)
        _model = State(initialValue: document)
        #if os(iOS)
        // Only where it will lay out as a column. An inspector that has to
        // overlay swallows the reader's first touch; see
        // `inspectorColumnMinimumWidth`.
        // Not at the accessibility text sizes: there the library's sidebar is
        // a column of 420–460 points, and Document Tools beside it left the
        // page about 240 — too narrow for its tool bar, whose Lasso could not
        // even be tapped (iPad Air 13, French XXXL, 2026-11-20). The panel
        // stays one tap away.
        _isShowingPDFTools = State(initialValue: UIDevice.current.userInterfaceIdiom == .pad
                                   && Self.activeWindowWidth() >= Self.inspectorColumnMinimumWidth
                                   && !UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory)
        #else
        _isShowingPDFTools = State(initialValue: true)
        #endif
        _textSession = State(initialValue: retainedState?.textSession ?? InlineTextSession(model: document))
        _importModel = State(initialValue: LibraryModel(session: session))
        _stickerShelf = State(initialValue: StickerShelf(document: document))
    }

    private var isCompact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    /// Below this width SwiftUI stops laying `.inspector` out as a column and
    /// presents it as an **overlay**, and that overlay's tap-outside-to-dismiss
    /// swallows the first touch outside it — so opening a document with the
    /// tools panel already up cost the user their first tap or first pinch.
    ///
    /// Measured, first tap on a tool after opening a notebook: 834pt (11-inch
    /// iPad portrait) **eaten**; 1032pt (13-inch portrait), 1210pt and 1376pt
    /// (landscape) all landed. The switch therefore sits between 834 and 1032,
    /// and 900 is inside that bracket rather than guessed. Auto-presenting is
    /// skipped below it; the toolbar button still opens the panel by hand,
    /// which costs a deliberate tap instead of a surprising one.
    static let inspectorColumnMinimumWidth: CGFloat = 900

    #if os(iOS)
    /// The active window's width, read before the editor is ever on screen.
    ///
    /// The decision has to happen here rather than from a later layout pass:
    /// presenting the inspector *after* the editor has appeared costs a touch
    /// of its own even at widths where it lays out as a column — measured, a
    /// 13-inch iPad in landscape lost its first tap that way. Deciding up
    /// front keeps the original, working presentation path and changes only
    /// whether it is taken.
    static func activeWindowWidth() -> CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }?
            .bounds.width
            ?? UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.screen.bounds.width }
                .first
            ?? 0
    }
    #endif

    /// The editor's modifiers are applied by the seven functions below, in
    /// this order, rather than as one chain here, and that is not a matter of
    /// taste. Every modifier wraps all that was chained before it in a new
    /// value, and an unoptimised build keeps each of those values on the
    /// stack until the function returns. As a single chain of some
    /// seventy-five modifiers this body needed 885 KB of stack to run. An
    /// iPhone or iPad gives its main thread 1 MB, where the Mac and the
    /// Simulator gave 8, so the editor passed every Simulator and Mac check
    /// and then crashed on a real iPad as it opened (2026-11-15).
    ///
    /// Split this way each function's values are gone when it returns, and
    /// nothing else changes: the view built is the same view, of the same
    /// type, evaluated in this one `body` as before, so everything read
    /// along the way still re-evaluates the whole editor. (Turning the runs
    /// into `ViewModifier`s saves more stack but each then re-evaluates on
    /// its own, and a stroke drawn at night stopped showing until the pen
    /// was put down.) Put a new modifier in the function it belongs with,
    /// and start another function rather than let one grow past a dozen.
    var body: some View {
        readingView(readerServices(pageSources(templateDialogs(documentSheets(toolSheets(exportAndPictures(lifecycle(toolsPanel(pencilShortcuts(bars(pages)))))))))))
    }

    /// The pages themselves, or what stands in for them while there are none.
    private var pages: some View {
        Group {
            if !model.hasLoaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.pages.isEmpty {
                ContentUnavailableView {
                    Label(L10n.emptyDocumentTitle, systemImage: "doc")
                } description: {
                    Text(L10n.emptyDocumentMessage)
                } actions: {
                    // A notebook's page is blank paper, not a file: the same
                    // Add Page as its tools, not the file picker. Nothing to
                    // add while read only.
                    if model.isReadOnly {
                        EmptyView()
                    } else if isNotebook {
                        Button(L10n.addNotebookPage) {
                            notebookPageRequest = NotebookPageRequest(after: nil, template: .blank)
                        }
                        .accessibilityIdentifier("empty-add-notebook-page")
                    } else {
                        Button(L10n.addPages) { openFilePicker(.add) }
                    }
                }
            } else if isCompact {
                VStack(spacing: 0) {
                    PageViewer(model: model, textSession: textSession, zoom: $zoom, showsZoomButtons: false,
                               isMarkingUp: isMarkingUp, fingerDrawing: isFingerDrawing, undoManager: undoManager,
                               inkTool: inkTool, tools: toolSettings.settings,
                               usesStudioTools: true, selectAllRequest: lassoSelectAllRequest,
                               fitWidthRequest: fitWidthRequest,
                               onLeaveSelection: { isMarkingUp = false },
                               appendNotebookPage: isNotebook && !model.isReadOnly ? { appendContinuation(after: $0) } : nil,
                               canAppendNotebookPage: !isToolBusy && !textSession.isSelected, find: find,
                               textSelection: textSelection, zoomWindowShown: $isShowingZoomWindow,
                               measuring: $isMeasuring, fillingFields: $isFillingFields,
                               turnPage: isNotebook ? nil : { turnPage($0) })
                        // One point of padding keeps the scroll view from
                        // extending under the toolbar above it. Without it
                        // the hidden top of a page taller than the screen
                        // lies beneath the toolbar and, to accessibility,
                        // on top of it: the tool buttons are then reported as
                        // covered. The page strip used to sit in that gap.
                        .padding(.top, 1) // odd on purpose: one point, see above
                }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        PageViewer(model: model, textSession: textSession, zoom: $zoom, showsZoomButtons: true, isMarkingUp: isMarkingUp,
                                   fingerDrawing: isFingerDrawing, undoManager: undoManager,
                                   inkTool: inkTool, tools: toolSettings.settings,
                                   usesStudioTools: true, selectAllRequest: lassoSelectAllRequest,
                                   fitWidthRequest: fitWidthRequest,
                               onLeaveSelection: { isMarkingUp = false },
                               appendNotebookPage: isNotebook && !model.isReadOnly ? { appendContinuation(after: $0) } : nil,
                               canAppendNotebookPage: !isToolBusy && !textSession.isSelected, find: find,
                               textSelection: textSelection,
                               twoPages: isTwoPages && !isNotebook, coverAlone: isCoverAlone,
                               zoomWindowShown: $isShowingZoomWindow, measuring: $isMeasuring,
                               fillingFields: $isFillingFields, turnPage: isNotebook ? nil : { turnPage($0) })
                    }
                }
            }
        }
    }

    /// The title and its menu, and the bars above and below the page.
    @inline(never)
    private func bars<Content: View>(_ content: Content) -> some View {
        content
            // Over the page, so below the bars that stay while the toolbars
            // are hidden (Read Aloud's, a note being placed, find): never on
            // top of their own buttons.
            .overlay(alignment: .topTrailing) { if isHidingChrome { showToolbarsButton } }
            .onChange(of: zoom) { _, value in retainedState?.zoom = value }
            .navigationTitle(model.item?.name ?? "")
            // The title's ▾ menu, as in the mockups.
            .toolbarTitleMenu { titleMenu }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // iPad: title at the leading edge, editing tools in the middle.
            .toolbarRole(isCompact ? .automatic : .editor)
            #endif
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if let workspaceHeader, !isHidingChrome { workspaceHeader }
                    // A notebook whose last page was deleted keeps its tool bar,
                    // so Undo and Add Page stay in reach (its page tools turn
                    // off with no page to act on).
                    if model.isReadOnly && !isHidingChrome {
                        // Even with no pages, so it can always be left.
                        readOnlyBar
                    } else if (!model.pages.isEmpty || isNotebook) && !isHidingChrome {
                        NotebookToolbar(editor: self)
                    }
                    if find.isPresented && !model.pages.isEmpty {
                        DocumentFindBar(find: find, model: model) { id in
                            Task { if await textSession.finish(undoManager: undoManager) { model.selectedPageID = id } }
                        }
                    }
                    if readAloud.isActive && !model.pages.isEmpty {
                        ReadAloudBar(readAloud: readAloud, model: model)
                    }
                    if textSession.hasFailure && (model.selectedPageID != textSession.page?.id ||
                        !model.pages.contains(where: { $0.id == textSession.page?.id })) {
                        InlineTextRecoveryBar(session: textSession, undoManager: undoManager)
                            .background(Theme.surface)
                    }
                    if model.notePlacement != nil { NotePlacementBar(model: model) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // A phone's keyboard leaves little enough of the page; the palette
                // would cover what is left, including the hit just found.
                if !model.pages.isEmpty && !isHidingChrome && !(isCompact && (textSession.isSelected || find.isTyping)) {
                    studioPalette.opacity(textSession.isSelected ? 0 : 1)
                        .allowsHitTesting(!textSession.isSelected)
                        .accessibilityHidden(textSession.isSelected)
                } else if model.pages.isEmpty && isNotebook && isCompact && !model.isReadOnly {
                    emptyNotebookHistory
                }
            }
    }

    /// The tools panel, as a drawer or as a column, and the toolbar that opens it.
    @inline(never)
    private func toolsPanel<Content: View>(_ content: Content) -> some View {
        content
            .overlay {
                // A phone has no room for a column, so the same panel rises from
                // the bottom instead — drawn here, not as a system sheet, because
                // the tools in it open sheets of their own.
                if !usesPDFToolsSidebar && isShowingPDFTools {
                    UtilitiesDrawer(close: { closeUtilities() }) { PDFToolsSidebar(editor: self) }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: isPresentingOverUtilities) { _, presenting in
                if presenting && !usesPDFToolsSidebar { isShowingPDFTools = false }
            }
            .toolbar { toolbar }
            // Preserve the former sheet's transaction boundary while keeping the page visible.
            .disabled(usesPDFToolsSidebar && (isShowingExport || isShowingCompress))
            .inspector(isPresented: inspectorBinding) {
                PDFToolsSidebar(editor: self)
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
            }
            .navigationBarBackButtonHidden()
            .modifier(ChromeHiding(isHiding: $isHidingChrome))
            // A menu command (Page → Find, ⇧⌘E) opening find or Document
            // Tools brings the toolbars back, rather than opening them
            // underneath with two things answering Escape.
            .onChange(of: find.isPresented) { _, shown in if shown && isHidingChrome { isHidingChrome = false } }
            .onChange(of: isShowingPDFTools) { _, shown in if shown && isHidingChrome { isHidingChrome = false } }
            .modifier(ReadOnlyClamp(isReadOnly: model.isReadOnly, textSession: textSession, isMarkingUp: $isMarkingUp,
                                    isMeasuring: $isMeasuring, isFillingFields: $isFillingFields,
                                    isShowingPDFTools: $isShowingPDFTools, isShowingZoomWindow: $isShowingZoomWindow,
                                    putDownOthers: {
                                        model.notePlacement = nil
                                        pencilPalette = nil
                                        openToolPanel = nil
                                        isRenaming = false
                                    }))
    }

    /// What the editor does as it comes and goes and as the document loads,
    /// with the prompts that belong to the document as a whole.
    @inline(never)
    private func lifecycle<Content: View>(_ content: Content) -> some View {
        content
            .modifier(DocumentAudioPresentation(audio: model.audio, isShowingRecordings: $isShowingRecordings,
                                                isReadOnly: model.isReadOnly))
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { Task { await textSession.commitAndFlush(undoManager: undoManager) } }
                // Without background audio the system silences the app anyway;
                // paused, it carries on from the same word when the reader is back.
                if phase == .background { readAloud.pause() }
            }
            .onAppear {
                editingGuard.owner = editingOwner
                editingGuard.finish = { await finishEditing() }
                commandContext = makeCommandContext()
                let settings = toolSettings
                textSession.styleForNewBox = { settings.settings.text.apply(to: &$0) }
            }
            .onDisappear {
                readAloud.stop()
                // The files' own layers again: a choice lasts while the document is open.
                model.session.layerViews.reset(model.pages.compactMap {
                    if case .pdfPage(let asset, _) = $0.content { asset } else { nil }
                }, renderer: model.session.environment?.renderer)
                Task { await textSession.commitAndFlush(undoManager: undoManager) }
                if editingGuard.owner == editingOwner {
                    editingGuard.owner = nil
                    editingGuard.finish = nil
                }
            }
            .alert(L10n.renameTitle, isPresented: $isRenaming) {
                TextField(L10n.renamePlaceholder, text: $renameText)
                Button(L10n.cancel, role: .cancel) {}
                Button(L10n.ok) {
                    let name = renameText
                    Task { await model.rename(to: name) }
                }
            }
            .alert(L10n.goToPage, isPresented: $isShowingGoToPage) {
                TextField(L10n.goToPageField, text: $goToPageText)
                    #if os(iOS)
                    // A phone's number pad sits below the alert. An iPad's
                    // floats over it, and its first tap anywhere else only
                    // closes the pad, so Go took two taps (2026-11-20). The
                    // keyboard on its number keys stays docked.
                    .keyboardType(UIDevice.current.userInterfaceIdiom == .pad ? .numbersAndPunctuation : .numberPad)
                    #endif
                Button(L10n.cancel, role: .cancel) {}
                Button(L10n.goToPageGo) {
                    guard let index = PageNumberEntry.pageIndex(for: goToPageText, pageCount: model.pages.count)
                    else { return }
                    model.selectedPageID = model.pages[index].id
                }
            } message: {
                Text(L10n.goToPageMessage(model.pages.count))
            }
            .onChange(of: model.hasLoaded, initial: true) { _, loaded in
                guard loaded, !didChooseInitialTool else { return }
                didChooseInitialTool = true
                // A notebook opens with Select in hand (owner, 2026-11-29):
                // nothing armed, so a finger scrolls and turns the pages and
                // text boxes and pictures can be moved. The pen is what the
                // drawing toggle picks up.
                if isNotebook { inkTool = .pen; isMarkingUp = false }
            }
            .task(id: model.session.changeToken) { await model.load() }
            // A search hit asking for a page of this document while it is open.
            .task(id: model.session.pageRequest) { model.applyPageRequest() }
            // Opening a document that is only in iCloud fetches it.
            .task(id: model.itemID) { await model.session.sync?.downloadIfNeeded(model.itemID) }
            .task(id: model.selectedPageID) { await model.loadSelectedPageObjects() }
            #if DEBUG
            // Dev/screenshot hooks: `-PaperTackDebugShowExport YES`, `-PaperTackDebugShowCrop YES`,
            // `-PaperTackDebugShowMarkup YES` (iPad), `-PaperTackDebugShowOutline YES`.
            .task {
                isShowingExport = UserDefaults.standard.bool(forKey: "PaperTackDebugShowExport")
                isShowingCrop = UserDefaults.standard.bool(forKey: "PaperTackDebugShowCrop")
                isShowingRedact = UserDefaults.standard.bool(forKey: "PaperTackDebugShowRedact")
                isShowingCompare = UserDefaults.standard.bool(forKey: "PaperTackDebugShowCompare")
                isShowingCompress = UserDefaults.standard.bool(forKey: "PaperTackDebugShowCompress")
                if UserDefaults.standard.bool(forKey: "PaperTackDebugShowMarkup") { isMarkingUp = true }
                isShowingOutline = UserDefaults.standard.bool(forKey: "PaperTackDebugShowOutline")
            }
            #endif
            .proPaywall(Binding(get: { model.proPaywall }, set: { model.proPaywall = $0 }))
            .alert(model.presentedError?.title ?? "", isPresented: errorBinding, presenting: model.presentedError) { _ in
                Button(L10n.ok, role: .cancel) {}
            } message: { error in
                Text(error.message)
            }
    }

    /// Export and Compress, as sheets or in the tools panel, and choosing a picture.
    @inline(never)
    private func exportAndPictures<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: isShowingPDFTools) { _, showing in
                if !showing && usesPDFToolsSidebar {
                    isShowingExport = false
                    isShowingCompress = false
                }
            }
            .onChange(of: isShowingCompress) { _, showing in
                if showing && usesPDFToolsSidebar { isShowingPDFTools = true }
            }
            .sheet(isPresented: usesPDFToolsSidebar ? .constant(false) : $isShowingCompress) { CompressSheet(itemID: model.itemID) }
            .alert(L10n.splitDoneTitle, isPresented: Binding(get: { splitCount != nil }, set: { if !$0 { splitCount = nil } })) {
                Button(L10n.ok, role: .cancel) {}
            } message: { Text(L10n.splitDoneMessage(splitCount ?? 0)) }
            .onChange(of: isShowingExport) { _, showing in
                if !showing { exportFormat = nil }
                else if usesPDFToolsSidebar { isShowingPDFTools = true }
            }
            .sheet(isPresented: usesPDFToolsSidebar ? .constant(false) : $isShowingExport) {
                ExportLoader(itemID: model.itemID, currentPageID: model.selectedPageID, initialFormat: exportFormat)
            }
            .fileImporter(isPresented: $isShowingImagePicker,
                          allowedContentTypes: [.image], onCompletion: insertPickedImage)
            .photosPicker(isPresented: $isShowingPhotoPicker, selection: $selectedPhoto,
                          matching: .images, preferredItemEncoding: .compatible)
            .task(id: selectedPhoto) {
                guard let selectedPhoto, let page = photoTargetPage else { return }
                isLoadingPhoto = true
                defer { isLoadingPhoto = false }
                do {
                    guard let data = try await selectedPhoto.loadTransferable(type: Data.self) else {
                        importModel.reportPickerFailure()
                        return
                    }
                    try Task.checkCancellation()
                    // Read Only came on while the photo loaded: it is not added.
                    guard !model.isReadOnly else { return }
                    try await model.addImage(data, named: nil, to: page, undoManager: undoManager)
                } catch is CancellationError {
                    // Leaving the editor cancels the load without inserting anything.
                } catch {
                    model.presentedError = .saveFailed()
                }
            }
    }

    /// Saving the page as a template, and renaming or deleting one. System
    /// alerts and sheets: their fields and buttons do not carry SwiftUI
    /// identifiers, so tests find them through `app.alerts` and `app.sheets`.
    @inline(never)
    private func templateDialogs<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $isShowingCleanup) {
                CleanupSheet(document: model, undoManager: undoManager)
            }
            .sheet(item: $textStampPage) { page in
                StampSheet(document: model, page: page, undoManager: undoManager)
            }
            .sheet(isPresented: $isShowingDetails) {
                if let page = model.selectedPage {
                    DetailsSheet(itemID: model.itemID, pageID: page.id, session: model.session)
                }
            }
            .alert(L10n.templatesNamePrompt, isPresented: $isNamingTemplate) {
                TextField(L10n.templatesNameField, text: $templateName)
                Button(L10n.cancel, role: .cancel) {}
                Button(L10n.templatesSave) {
                    guard let page = model.selectedPageID else { return }
                    let name = templateName
                    Task {
                        do { try await model.saveTemplate(from: page, named: name) } catch { model.presentedError = .saveFailed() }
                    }
                }
            } message: { Text(L10n.templatesSaveDetail) }
            .alert(L10n.templatesRenameTitle, isPresented: Binding(get: { renamingTemplate != nil },
                                                                   set: { if !$0 { renamingTemplate = nil } })) {
                TextField(L10n.templatesNameField, text: $templateRename)
                Button(L10n.cancel, role: .cancel) {}
                Button(L10n.rename) {
                    guard let template = renamingTemplate else { return }
                    let name = templateRename
                    Task {
                        do { try await model.renameSavedTemplate(template.id, to: name) } catch { model.presentedError = .saveFailed() }
                    }
                }
            }
            .confirmationDialog(L10n.templatesDeleteTitle(deletingTemplate?.name ?? ""),
                                isPresented: Binding(get: { deletingTemplate != nil }, set: { if !$0 { deletingTemplate = nil } }),
                                titleVisibility: .visible) {
                Button(L10n.delete, role: .destructive) {
                    guard let template = deletingTemplate else { return }
                    Task {
                        do { try await model.deleteSavedTemplate(template.id) } catch { model.presentedError = .saveFailed() }
                    }
                }
                Button(L10n.cancel, role: .cancel) {}
            } message: { Text(L10n.templatesDeleteDetail) }
    }

    /// The tool in hand: Select, or the drawing tool armed.
    private var inHandTool: EditorTool { PencilShortcuts.inHand(isMarkingUp: isMarkingUp, tool: inkTool) }

    /// Whether Apple Pencil's double-tap and squeeze act here: on a document
    /// with pages, not read only, with nothing covering it. Read only they
    /// do nothing at all, so no tool or palette is waiting when editing is
    /// allowed.
    private var pencilShortcutsEnabled: Bool {
        var covered = isPresentingOverUtilities || readingViewRequest != nil
        #if os(iOS)
        covered = covered || presentation != nil
        #endif
        return model.hasLoaded && !model.pages.isEmpty && !model.isReadOnly && !covered
    }

    /// Apple Pencil's double-tap and squeeze (iPad): the reader's choice in
    /// Settings acted on, the tool in hand before tracked for switching
    /// back, and the squeeze's palette. Inside the tools panel, so the
    /// palette is placed over the page and never over Document Tools. In
    /// debug builds four keys stand in for the pencil, for UI tests, through
    /// the same way in.
    @inline(never)
    private func pencilShortcuts<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: inHandTool) { old, _ in previousTool = old }
            #if os(iOS)
            .background {
                PencilInteractionHost(isEnabled: pencilShortcutsEnabled) { action, location in
                    handlePencil(action, at: location)
                }
            }
            .overlay { pencilPaletteOverlay }
            #if DEBUG
            .background { debugPencilKeys }
            #endif
            #endif
    }

    /// One double-tap or squeeze, as the rules in `PencilShortcuts` say.
    private func handlePencil(_ action: PencilAction, at location: CGPoint?) {
        guard pencilShortcutsEnabled else { return }
        switch PencilShortcuts.outcome(of: action, inHand: inHandTool, previous: previousTool, openPanel: openToolPanel) {
        case .take(let tool):
            pencilPalette = nil
            Task { await pickUp(tool) }
        case .openSettings(let tool):
            pencilPalette = nil
            Task { if await pickUp(tool) { openToolPanel = tool } }
        case .closeSettings:
            openToolPanel = nil
        case .togglePalette:
            pencilPalette = pencilPalette == nil ? PencilPaletteRequest(location: location) : nil
        case .nothing:
            break
        }
    }

    /// Puts `tool` in hand as the toolbar does: a box being typed in is
    /// saved first (false when it could not be), any panel closes, and
    /// Select puts the drawing tool down.
    @discardableResult
    private func pickUp(_ tool: EditorTool) async -> Bool {
        guard await textSession.finish(undoManager: undoManager) else { return false }
        openToolPanel = nil
        if let mode = tool.markupTool {
            inkTool = mode
            isMarkingUp = true
        } else {
            textSession.isPlacing = false
            textSession.placesCallout = false
            isMarkingUp = false
        }
        return true
    }

    #if os(iOS)
    /// The squeeze's palette beside the tip; a tap anywhere else puts it away.
    @ViewBuilder private var pencilPaletteOverlay: some View {
        if let request = pencilPalette, !model.isReadOnly {
            GeometryReader { proxy in
                ZStack {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { pencilPalette = nil }
                        .accessibilityHidden(true)
                    PencilToolPalette(inHand: inHandTool, pick: { tool in
                        pencilPalette = nil
                        Task { await pickUp(tool) }
                    }, settings: inHandTool == .select ? nil : {
                        pencilPalette = nil
                        openToolPanel = inHandTool
                    })
                    .fixedSize()
                    .position(PencilShortcuts.palettePosition(near: request.location, in: proxy.size))
                }
            }
        }
    }
    #endif

    #if os(iOS) && DEBUG
    /// ⌃⌥⌘E, P, C and S stand for a double-tap set to switch to the eraser,
    /// switch to the last tool, or show the colour palette, and a squeeze —
    /// through `PencilInteractionHost.deliver`, as UIKit's events go. UI
    /// tests cannot touch an Apple Pencil; this is the rest of the way.
    private var debugPencilKeys: some View {
        let keys: [(KeyEquivalent, UIPencilPreferredAction)] = {
            var keys: [(KeyEquivalent, UIPencilPreferredAction)] = [("e", .switchEraser), ("p", .switchPrevious),
                                                                    ("c", .showColorPalette)]
            if #available(iOS 17.5, *) { keys.append(("s", .showContextualPalette)) }
            return keys
        }()
        return ZStack {
            ForEach(keys.indices, id: \.self) { index in
                Button {
                    PencilInteractionHost.deliver(keys[index].1, at: nil) { action, location in
                        handlePencil(action, at: location)
                    }
                } label: { Text(verbatim: "") }
                .keyboardShortcut(keys[index].0, modifiers: [.control, .option, .command])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
    #endif

    /// Sheets about the document as a whole, beside `toolSheets`, which is
    /// already past a dozen.
    @inline(never)
    private func documentSheets<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $isShowingAttachments) { PDFAttachmentsSheet(model: model) }
            .sheet(isPresented: $isShowingLayers) { PDFLayersSheet(model: model) }
            .sheet(isPresented: $isShowingSignatures) { PDFSignaturesSheet(model: model) }
            .sheet(isPresented: $isShowingProperties) { DocumentPropertiesSheet(model: model) }
            .sheet(isPresented: $isShowingFindRedact) { FindRedactSheet(document: model, undoManager: undoManager) }
            .sheet(isPresented: $isShowingFlashcards) { FlashcardsSheet(model: model) }
    }

    /// The sheet each page tool opens where there is no tools panel to hold it.
    @inline(never)
    private func toolSheets<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $isShowingOutline) {
                DocumentOutlineSheet(model: model, bookmarks: bookmarks) { id in
                    Task { if await textSession.finish(undoManager: undoManager) { model.selectedPageID = id } }
                }
            }
            .sheet(isPresented: $isShowingCrop) {
                if let page = model.selectedPage {
                    CropEditor(page: page) { crop in
                        Task { await model.setCrop(crop, undoManager: undoManager) }
                    }
                }
            }
            .sheet(isPresented: $isShowingCompare) {
                CompareSheet(originalID: model.itemID, session: model.session)
            }
            .sheet(isPresented: $isShowingRedact) {
                if let page = model.selectedPage {
                    RedactEditor(model: model, page: page, undoManager: undoManager)
                }
            }
            .sheet(item: $notebookPageRequest) { request in
                NotebookPageSheet(model: model, request: request, undoManager: undoManager)
            }
            .sheet(isPresented: $isShowingPDFForm) {
                PDFFormSheet(model: model, onClose: { clearFormDraft(); isShowingPDFForm = false },
                             retainedSession: retainedState?.formSession ?? formSession) { armText() }
                             findFields: { startFillingFields() }
            }
            .sheet(item: $signaturePage) { page in
                SignatureSheet(model: model, page: page, undoManager: undoManager,
                               onClose: { clearSignatureDraft(page.id); signaturePage = nil },
                               retainedDraft: retainedState?.signatureDrafts[page.id] ?? signatureDrafts[page.id])
            }
            .sheet(item: $stampPage) { page in
                ShapeAnnotationSheet(model: model, page: page, undoManager: undoManager, stampsOnly: true)
            }
            .sheet(item: $shapePage) { page in
                ShapeAnnotationSheet(model: model, page: page, undoManager: undoManager)
            }
            .sheet(item: $commentsPage) { page in
                PageCommentsSheet(model: model, pageID: page.id, undoManager: undoManager)
            }
            .sheet(item: $annotationPage) { page in
                TextAnnotationSheet(model: model, pageID: page.id, undoManager: undoManager, initialStyle: annotationStyle)
            }
            .sheet(item: $managedMarkupPage) { page in
                MarkupManagerSheet(model: model, pageID: page.id, undoManager: undoManager)
            }
            .sheet(isPresented: $isShowingOCR) {
                OCRPanel(model: model, undoManager: undoManager, beforeAction: { await finishTextForPanelAction() })
            }
            .sheet(isPresented: $isShowingPageOrganizer) {
                DocumentPagesSheet(model: model, undoManager: undoManager)
            }
    }

    /// Where new pages come from: a file, the camera, a document that needs its password.
    @inline(never)
    private func pageSources<Content: View>(_ content: Content) -> some View {
        content
            // Adding or replacing a page needs something we can make pages from.
            .fileImporter(isPresented: $isShowingFilePicker, allowedContentTypes: LibraryView.pageTypes,
                          allowsMultipleSelection: filePurpose != .replace) { result in
                let purpose = filePurpose
                guard case .success(let urls) = result else {
                    importModel.reportPickerFailure()
                    return
                }
                guard !urls.isEmpty else { return }
                switch purpose {
                case .replace:
                    Task {
                        await importModel.prepareFile(urls[0]) { prepared in
                            await model.replaceSelectedPage(with: prepared, undoManager: undoManager)
                        }
                    }
                case .add:
                    let after = model.selectedPageID
                    Task {
                        await importModel.importFiles(urls, into: model.itemID, after: after,
                                                      canAddPages: { [model] in !model.isReadOnly })
                    }
                }
            }
            #if os(iOS)
            .fullScreenCover(item: $photoCameraPage) { page in
                PhotoCameraView { outcome in
                    photoCameraPage = nil
                    switch outcome {
                    case .captured(let data):
                        isLoadingPhoto = true
                        Task {
                            defer { isLoadingPhoto = false }
                            guard !model.isReadOnly else { return }
                            do {
                                try await model.addImage(data, named: nil, to: page, undoManager: undoManager)
                            } catch {
                                model.presentedError = .saveFailed()
                            }
                        }
                    case .cancelled:
                        break
                    case .failed:
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle,
                                                             message: L10n.photoCaptureFailed)
                    }
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(item: $cameraPurpose) { purpose in
                DocumentCameraView { outcome in
                    cameraPurpose = nil
                    switch outcome {
                    case .scanned(let images):
                        let name = model.item?.name ?? ""
                        Task {
                            await importModel.prepareImages(images, name: name) { prepared in
                                switch purpose {
                                case .add: await model.insertPages(prepared)
                                case .replace: await model.replaceSelectedPage(with: prepared, undoManager: undoManager)
                                }
                            }
                        }
                    case .cancelled:
                        break
                    case .failed:
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.scanFailed)
                    }
                }
                .ignoresSafeArea()
            }
            #endif
            .alert(importModel.presentedError?.title ?? "", isPresented: importErrorBinding, presenting: importModel.presentedError) { _ in
                Button(L10n.ok, role: .cancel) {}
            } message: { error in
                Text(error.message)
            }
            .modifier(PasswordPrompt(model: importModel))
    }

    /// The reading view: the document's text reflowed to the screen, full
    /// screen on iPhone and iPad. Turning to a page from it closes it there.
    @inline(never)
    private func readingView<Content: View>(_ content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $readingViewRequest) { request in readingViewContent(request) }
        #else
        content.sheet(item: $readingViewRequest) { request in readingViewContent(request) }
        #endif
    }

    private func readingViewContent(_ request: ReadingViewRequest) -> some View {
        ReadingView(model: model, request: request) { id in
            readingViewRequest = nil
            Task { if await textSession.finish(undoManager: undoManager) { model.selectedPageID = id } }
        }
    }

    /// Reading: print, night mode, read aloud, bookmarks, and the menu commands.
    @inline(never)
    private func readerServices<Content: View>(_ content: Content) -> some View {
        content
            .documentPrinting(printer)
            .environment(\.pageNightMode, isNightMode)
            .environment(\.readAloud, readAloud)
            // Reading follows the reader: turning the page restarts it there.
            .onChange(of: model.selectedPageID) { _, id in readAloud.pageChanged(to: id) }
            .documentBookmarks(bookmarks, model: model) { id in
                Task { if await textSession.finish(undoManager: undoManager) { model.selectedPageID = id } }
            }
            .focusedSceneValue(\.documentCommands, commandContext)
            .focusedSceneValue(\.documentPrinter, printer)
            .focusedSceneValue(\.readerBookmarks, bookmarks)
            .focusedSceneValue(\.readAloud, readAloud)
        #if os(iOS)
            // Presenting: the document full screen; closing it leaves the reader on the page last shown.
            .fullScreenCover(item: $presentation) { request in
                PresentationView(pages: model.pages, start: request.start, notes: request.notes) { last in
                    if model.pages.indices.contains(last) { model.selectedPageID = model.pages[last].id }
                }
                .environment(model.session)
            }
            .sheet(item: $speakerNoteDraft) { request in
                SpeakerNotesSheet(request: request) { text in
                    Task { await model.setSpeakerNote(text, on: request.pageID, undoManager: undoManager) }
                }
            }
        #endif
    }

    private var isToolBusy: Bool {
        (retainedState?.isToolBusy ?? false) || pageToolBusy || isAppendingNotebookPage ||
        signatureDrafts.values.contains(where: { $0.busy }) || (formSession?.saving ?? false)
    }

    private func appendContinuation(after pageID: PageID) {
        guard !isToolBusy, !editingGuard.isClosing, !textSession.isSelected else { return }
        isAppendingNotebookPage = true
        Task {
            defer { isAppendingNotebookPage = false }
            guard await textSession.finish(undoManager: undoManager), !editingGuard.isClosing else { return }
            do { try await model.appendNotebookPage(after: pageID, undoManager: undoManager) }
            catch { model.presentedError = .saveFailed() }
        }
    }

    private func finishEditing() async -> Bool {
        guard !isToolBusy else { return false }
        return await textSession.finish(undoManager: undoManager)
    }

    private func clearSignatureDraft(_ id: PageID) {
        retainedState?.signatureDrafts[id] = nil
        signatureDrafts[id] = nil
    }

    private func clearFormDraft() {
        retainedState?.formSession = nil
        formSession = nil
    }

    /// Panel operations may mark themselves busy before invoking this gate.
    private func finishTextForPanelAction() async -> Bool {
        guard !editingGuard.isClosing else { return false }
        guard await textSession.finish(undoManager: undoManager) else { return false }
        return !editingGuard.isClosing
    }

    private func finishForAction() async -> Bool {
        guard !editingGuard.isClosing else { return false }
        guard await finishEditing() else { return false }
        return !editingGuard.isClosing
    }

    private func finishThen(_ action: @escaping () -> Void) {
        Task { if await finishForAction() { action() } }
    }

    /// Opens a Pro tool's screen, or, for a free user once products are
    /// configured, the paywall naming it.
    private func openProTool(_ feature: ProFeature, _ open: () -> Void) {
        guard SubscriptionStore.shared.allows(feature) else { model.proPaywall = feature; return }
        open()
    }

    private func makeCommandContext() -> DocumentCommandContext {
        DocumentCommandContext(model: model, undoManager: undoManager,
            showExport: { finishThen { isShowingExport = true } },
            showAddPages: { finishThen { openFilePicker(.add) } },
            showReplacePage: { finishThen { openFilePicker(.replace) } },
            showCrop: { finishThen { isShowingCrop = true } },
            showOutline: { finishThen { isShowingOutline = true } },
            showFind: { finishThen { find.isPresented = true } },
            showGoToPage: { showGoToPage() },
            showTextBox: { armText() },
            showInsertImage: { finishThen { isShowingImagePicker = true } },
            beforeAction: { await finishForAction() })
    }

    private var isNotebook: Bool { model.item?.kind == .notebook }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                Task { if await finishEditing() { closeEditor() } }
            } label: { Label(L10n.inlineBack, systemImage: "chevron.left") }
            .accessibilityIdentifier("editor-back")
        }
        if isCompact {
            // Keep the custom tools toggle in the bar: UIKit's automatic
            // overflow menu can omit custom toolbar views for longer titles.
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 4) {
                    CloudSyncStatusView(session: model.session, style: .compact)
                    findButton.frame(width: 44, height: 44)
                    exportButton.frame(width: 44, height: 44)
                    UtilitiesToggleButton(isOn: $isShowingPDFTools)
                        .disabled(isToolBusy || isShowingExport || isShowingCompress)
                }.labelStyle(.iconOnly).fixedSize()
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                CloudSyncStatusView(session: model.session, style: .compact)
                findButton
                exportButton
                UtilitiesToggleButton(isOn: $isShowingPDFTools)
                    .disabled(isToolBusy || isShowingExport || isShowingCompress)
            }
        }
    }

    /// Opens find, or closes it if it is already up. ⌘F lives on the button
    /// rather than in the menu bar, where the system keeps a Find of its own.
    private var findButton: some View {
        Button { toggleFind() } label: { Label(L10n.find, systemImage: "magnifyingglass") }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(model.pages.isEmpty)
            .accessibilityIdentifier("editor-find")
            .help(L10n.find)
    }

    private func toggleFind() {
        if find.isPresented { find.close() } else { finishThen { find.isPresented = true } }
    }

    @ViewBuilder
    private var titleMenu: some View {
        // Read only, the name stays (owner, 2026-12-03: "Yes, lock
        // everything except reading").
        if !model.isReadOnly {
            Button {
                renameText = model.item?.name ?? ""
                isRenaming = true
            } label: {
                Label(L10n.rename, systemImage: "pencil")
            }
            .accessibilityIdentifier("document-rename")
        }
        Button {
            Task { await model.setFavorite(!(model.item?.isFavorite ?? false)) }
        } label: {
            if model.item?.isFavorite == true {
                Label(L10n.removeFavorite, systemImage: "star.slash")
            } else {
                Label(L10n.addFavorite, systemImage: "star")
            }
        }
        Button {
            Task { if await textSession.finish(undoManager: undoManager) { isShowingExport = true } }
        } label: {
            Label(L10n.export, systemImage: "square.and.arrow.up")
        }
        .disabled(model.pages.isEmpty)
        Button { showGoToPage() } label: {
            Label(L10n.goToPage, systemImage: "arrow.right.doc.on.clipboard")
        }
        .disabled(model.pages.count < 2)
        Button { finishThen { readingViewRequest = ReadingViewRequest(start: model.selectedPageID) } } label: {
            Label(L10n.readingView, systemImage: "text.justify.left")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("document-reading-view")
        // Audio: Record (or Stop) and the list of recordings.
        if model.audio.isRecording {
            Button { Task { await model.audio.stopRecording() } } label: {
                Label(L10n.recordingStopMenu, systemImage: "stop.circle")
            }
            .accessibilityIdentifier("document-stop-recording")
        } else {
            Button { Task { await model.audio.startRecording() } } label: {
                Label(L10n.recordAudio, systemImage: "mic")
            }
            .disabled(model.audio.recorderState != .idle || model.isReadOnly)
            .accessibilityIdentifier("document-record-audio")
        }
        Button { finishThen { isShowingRecordings = true } } label: {
            Label(L10n.recordingsMenu, systemImage: "waveform")
        }
        .accessibilityIdentifier("document-recordings")
        // Contents: the file's own and the reader's bookmarks. The title menu
        // is its way in on iPhone and iPad; the Mac also has the Page menu.
        Button { finishThen { isShowingOutline = true } } label: {
            Label(L10n.outline, systemImage: "list.bullet.indent")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("document-contents")
        // Hide Toolbars (the GoodNotes quick wins): the page alone, for
        // reading; the corner button or Escape brings them back.
        Button {
            finishThen {
                isShowingPDFTools = false
                find.close()
                withAnimation { isHidingChrome = true }
            }
        } label: {
            Label(L10n.editorHideToolbars, systemImage: "arrow.up.left.and.arrow.down.right")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("document-hide-toolbars")
        // Read Only (the GoodNotes quick wins): a checkmark while it is on.
        Toggle(isOn: Binding(get: { model.isReadOnly }, set: { setReadOnly($0) })) {
            Label(L10n.editorReadOnly, systemImage: "lock")
        }
        // Always offered while on: a document whose pages have all gone
        // (deleted on another device) must still be able to leave it.
        .disabled(model.pages.isEmpty && !model.isReadOnly)
        .accessibilityIdentifier("document-read-only")
        Button { finishThen { isShowingProperties = true } } label: {
            Label(L10n.propertiesMenu, systemImage: "info.circle")
        }
        .accessibilityIdentifier("document-properties")
        Button { finishThen { isShowingFlashcards = true } } label: {
            Label(L10n.flashcardsMenu, systemImage: "rectangle.on.rectangle.angled")
        }
        .accessibilityIdentifier("document-flashcards")
        Button { finishThen { printer.print(model.itemID, in: model.session.environment) } } label: {
            Label(L10n.printMenu, systemImage: "printer")
        }
        .disabled(model.pages.isEmpty)
        #if os(iOS)
        Button {
            finishThen {
                Task {
                    let notes = await model.speakerNotes()
                    presentation = PresentationRequest(start: model.pages.firstIndex { $0.id == model.selectedPageID } ?? 0,
                                                       notes: notes)
                }
            }
        } label: {
            Label(L10n.presentationStart, systemImage: "play.rectangle")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("document-present")
        Button {
            guard let page = model.selectedPage, let index = model.pages.firstIndex(where: { $0.id == page.id }) else { return }
            finishThen {
                Task {
                    let text = await model.speakerNote(on: page.id)
                    speakerNoteDraft = SpeakerNoteRequest(pageID: page.id, pageNumber: index + 1,
                                                          pageCount: model.pages.count, text: text)
                }
            }
        } label: {
            Label(L10n.speakerNotes, systemImage: "note.text")
        }
        .disabled(model.selectedPage == nil || model.isReadOnly)
        .accessibilityIdentifier("document-speaker-notes")
        #endif
        Button { finishThen { readAloud.toggle(reading: model) } } label: {
            if readAloud.isActive {
                Label(L10n.readAloudStop, systemImage: "stop.circle")
            } else {
                Label(L10n.readAloudMenu, systemImage: "speaker.wave.2")
            }
        }
        .disabled(model.pages.isEmpty)
        BookmarkMenuItems(bookmarks: bookmarks, model: model, finishThen: finishThen)
    }

    /// Read Only on: what is being typed is saved first, then every tool
    /// is put down (`ReadOnlyClamp`). Off: the tools are back as they were.
    /// Either way it is remembered for the next opening
    /// (`DocumentModel.setReadOnly`).
    ///
    /// Each choice is counted, so On followed at once by Off ends off even
    /// if the typing On waits for is still being saved. On is not refused
    /// while a tool is busy: what that tool writes after it is refused by
    /// the model instead (`DocumentModel.store`).
    private func setReadOnly(_ on: Bool) {
        readOnlyChoice &+= 1
        let choice = readOnlyChoice
        Task {
            if on {
                guard !editingGuard.isClosing, await textSession.finish(undoManager: undoManager),
                      choice == readOnlyChoice else { return }
            }
            await model.setReadOnly(on, undoManager: undoManager)
        }
    }

    /// Brings the toolbars back (Hide Toolbars). Escape does the same.
    private var showToolbarsButton: some View {
        Button { withAnimation { isHidingChrome = false } } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.app(.body).weight(.semibold))
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .keyboardShortcut(.escape, modifiers: [])
        .accessibilityLabel(L10n.editorShowToolbars)
        .help(L10n.editorShowToolbars)
        .accessibilityIdentifier("editor-show-toolbars")
        .padding(Theme.Space.md)
    }

    /// In the tools' place while the document is read only: what it is, and
    /// the way back to editing.
    private var readOnlyBar: some View {
        HStack(spacing: 10) {
            Label(L10n.editorReadOnly, systemImage: "lock.fill")
                .font(.app(.subheadline).weight(.semibold))
                .foregroundStyle(EditorChrome.navy)
            Spacer(minLength: 8)
            Button { setReadOnly(false) } label: {
                Text(L10n.editorAllowEditing).font(.app(.subheadline).weight(.semibold))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("editor-allow-editing")
        }
        .padding(.horizontal, 16)
        .editorFloatingSurface(radius: 22)
        .frame(maxWidth: 620)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-read-only-bar")
    }

    private func showGoToPage() {
        goToPageText = ""
        finishThen { isShowingGoToPage = true }
    }


    /// A real View boundary defers the toolbar's large generic value until
    /// SwiftUI evaluates its own body. A computed property or Group evaluates
    /// it inside DocumentView.body, exhausting the device's debug-build stack.
    private struct NotebookToolbar: View {
        let editor: DocumentView

        var body: some View { editor.notebookTools }
    }

    /// The notes editor's main toolbar, in the content area so a native
    /// toolbar never collapses it into an overflow menu. It scrolls sideways
    /// when the window is narrower than the tools.
    private var notebookTools: some View {
        NotesEditorToolbar(store: toolSettings, session: textSession, markupTool: $inkTool,
                           isMarkingUp: $isMarkingUp, fingerDrawing: $isFingerDrawing,
                           openPanel: $openToolPanel, context: toolbarContext) {
            EmptyView()
        } trailing: {
            // No More menu: everything it held is in Document Tools, behind
            // the one toggle at the top right (owner, 2026-11-14).
            EmptyView()
        }
    }

    private var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private var toolbarContext: NotesToolbarContext {
        NotesToolbarContext(
            showsLabels: !isCompact, isCompact: isCompact, isPhone: isPhone, hasPage: model.selectedPage != nil,
            isChangingPage: model.isChangingNotebookPage, isLoadingPhoto: isLoadingPhoto,
            undoManager: undoManager, historyRevision: model.historyRevision,
            finishText: { await textSession.finish(undoManager: undoManager) },
            armText: { armText() },
            selectAll: { lassoSelectAllRequest += 1 },
            highlightText: model.selectedPage == nil || model.isRecognizing ? nil : { annotationStyle = .highlight; annotationPage = model.selectedPage },
            image: imageToolActions,
            insertSticker: { insertSticker($0) },
            insert: insertToolActions,
            stickerShelf: stickerShelf,
            placeSavedSticker: { placeSavedSticker($0) })
    }

    private var imageToolActions: ImageToolActions {
        var actions = ImageToolActions(photos: {
            isMarkingUp = false
            selectedPhoto = nil
            photoTargetPage = model.selectedPage
            isShowingPhotoPicker = true
        }, files: { isMarkingUp = false; isShowingImagePicker = true })
        #if os(iOS)
        actions.cameraSupported = PhotoCameraView.isSupported
        actions.camera = {
            guard let page = model.selectedPage else { return }
            isMarkingUp = false
            isLoadingPhoto = true
            Task {
                defer { isLoadingPhoto = false }
                guard await PhotoCameraView.requestAccess() else {
                    model.presentedError = PresentedError(title: L10n.genericErrorTitle,
                                                         message: L10n.photoCameraPermission)
                    return
                }
                photoCameraPage = page
            }
        }
        #endif
        return actions
    }

    private var insertToolActions: InsertToolActions {
        InsertToolActions(
            addPage: isNotebook ? { template in
                Task {
                    do { try await model.addNotebookPage(template, after: model.selectedPageID, undoManager: undoManager) }
                    catch { model.presentedError = .saveFailed() }
                }
            } : nil,
            importPages: { openFilePicker(.add) },
            textBox: { armText() },
            image: { openToolPanel = .image },
            dateAndTime: { insertDateAndTime() },
            divider: { insertDivider() },
            duplicatePage: {
                Task {
                    do { try await model.duplicateSelectedPage(undoManager: undoManager) }
                    catch { model.presentedError = .saveFailed() }
                }
            },
            organizePages: { openInspectorTool(.pages) },
            templates: model.savedTemplates,
            addPageFromTemplate: isNotebook ? { template in
                Task {
                    do { try await model.addNotebookPage(fromTemplate: template.id, after: model.selectedPageID,
                                                         undoManager: undoManager) }
                    catch { model.presentedError = .saveFailed() }
                }
            } : nil,
            saveTemplate: model.selectedPage == nil ? nil : {
                templateName = model.item?.name ?? ""
                isNamingTemplate = true
            },
            renameTemplate: { template in
                templateRename = template.name
                renamingTemplate = template
            },
            deleteTemplate: { template in deletingTemplate = template })
    }

    /// Places one of the app's own stickers on the selected page, as an image
    /// like any other: it can be moved, resized, deleted, undone and exported.
    private func insertSticker(_ sticker: Sticker) {
        guard let page = model.selectedPage, let data = StickerLibrary.pngData(for: sticker) else { return }
        isMarkingUp = false
        Task {
            do {
                try await model.addImage(data, named: "sticker-\(sticker.id).png", to: page,
                                         frame: DocumentModel.stickerFrame(on: page), undoManager: undoManager)
                toolSettings.update { $0.noteStickerUsed(sticker.id) }
            } catch { model.presentedError = .saveFailed() }
        }
    }

    /// Places one of your own stickers on the selected page, as an image.
    private func placeSavedSticker(_ sticker: SavedPictureStamp) {
        guard let page = model.selectedPage else { return }
        isMarkingUp = false
        Task { await stickerShelf.place(sticker, on: page, undoManager: undoManager) }
    }

    /// Today's date and the time, as a text box in the Text tool's current
    /// type settings. Typed text, so it can be corrected like any other.
    private func insertDateAndTime() {
        guard let page = model.selectedPage else { return }
        let style = toolSettings.settings.text
        let stamp = Date.now.formatted(date: .long, time: .shortened)
        isMarkingUp = false
        Task {
            do {
                try await model.addTextBox(to: page, text: stamp, fontSize: style.fontSize, color: style.color,
                                           alignment: style.alignment, undoManager: undoManager)
            } catch { model.presentedError = .saveFailed() }
        }
    }

    private func insertDivider() {
        guard let page = model.selectedPage else { return }
        let stroke = DocumentModel.dividerStroke(on: page, color: RGBAColor(red: 0.42, green: 0.44, blue: 0.56), width: 1.5)
        Task {
            do { try await model.addInkStroke(stroke, to: page, undoManager: undoManager) }
            catch { model.presentedError = .saveFailed() }
        }
    }

    private var usesPDFToolsSidebar: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }

    /// Document Utilities as a column on iPad and Mac; a phone shows the same
    /// state as a drawer instead.
    ///
    /// Decided by the kind of device, never by the size class. The column's
    /// own presence narrows the page, and a rule that read the width to
    /// decide whether to show the column could close it, widen the page, and
    /// open it again without end.
    private var inspectorBinding: Binding<Bool> {
        usesPDFToolsSidebar ? $isShowingPDFTools : .constant(false)
    }

    private func closeUtilities() {
        withAnimation(.easeInOut(duration: 0.25)) { isShowingPDFTools = false }
    }

    /// Whether something that presents itself — a sheet, a picker, a camera —
    /// has been asked for. On a phone the utilities drawer steps aside for it.
    private var isPresentingOverUtilities: Bool {
        var presenting = shapePage != nil || stampPage != nil || textStampPage != nil || commentsPage != nil || annotationPage != nil
            || managedMarkupPage != nil || signaturePage != nil || notebookPageRequest != nil
            || isShowingCrop || isShowingFilePicker || isShowingPDFForm || isShowingPageOrganizer
            || isShowingExport || isShowingAdjustments || isShowingOutline || isShowingImagePicker
            || isShowingPhotoPicker || isShowingCompress || isShowingOCR || isShowingRedact || isShowingFindRedact || isShowingCompare || isShowingDetails || isShowingCleanup
            || isShowingAttachments || isShowingSignatures || isShowingLayers
        #if os(iOS)
        presenting = presenting || cameraPurpose != nil || photoCameraPage != nil
        #endif
        return presenting
    }

    private var signatureButton: some View {
        Button { if let page = model.selectedPage { openInspectorTool(.signature(page)) } } label: {
            Label(L10n.signatureTitle, systemImage: "signature")
        }.accessibilityIdentifier("editor-signature")
    }

    private var formButton: some View {
        Button { openInspectorTool(.form) } label: {
            Label(L10n.formTitle, systemImage: "list.bullet.rectangle")
        }.accessibilityIdentifier("editor-fill-form")
    }

    private var pagesOrganizerButton: some View {
        Button { openInspectorTool(.pages) } label: {
            Label(L10n.pages, systemImage: "square.grid.2x2")
        }.accessibilityIdentifier("editor-pages")
    }

    // MARK: Document Tools sections

    /// Under the page thumbnails: add, organise, remove. Turning a page is the
    /// Edit card's Rotate, which asks which way; a second Rotate here with the
    /// same name and picture turned it at once (review, 2026-11-26).
    @ViewBuilder
    private var utilitiesPagesRow: some View {
        addPagesMenu {
            Label(L10n.documentUtilitiesAddPage, systemImage: "plus")
        }
        .menuTile()
        .disabled(textSession.isSelected)
        .accessibilityLabel(L10n.addOrReplacePages)
        .accessibilityIdentifier("strip-add-pages")
        Button { openInspectorTool(.pages) } label: {
            Label(L10n.toolsOrganize, systemImage: "square.grid.2x2")
        }
        .accessibilityIdentifier("editor-pages")
        deleteButton
    }

    @ViewBuilder
    private var utilitiesSections: some View {
        // A note is not a PDF: its card is named for what it edits.
        ToolGridSection(title: isNotebook ? L10n.utilitiesEditPages : L10n.toolsEditPDF,
                        systemImage: "slider.horizontal.below.square.filled.and.square",
                        storageKey: DocumentUtilitiesStorage.editExpanded, id: "utilities-section-edit") {
            cropButton
            // Each is switched off inside its own definition (it is used
            // elsewhere too), so the mark is told when to dim.
            rotateMenu.menuTile(dimmed: model.selectedPage == nil)
            filterMenu.menuTile(dimmed: model.selectedPage == nil)
            Button { runSplit() } label: { Label(L10n.toolsSplit, systemImage: "square.split.2x1") }
                .disabled(isToolBusy)
                .disabled(model.pages.count < 2, because: L10n.utilitiesNeedsTwoPages)
                .accessibilityIdentifier("utilities-split")
            Menu { replacePageItems } label: {
                Label(L10n.toolsReplacePage, systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard")
            }
            .menuTile()
            .disabled(model.selectedPage == nil)
            .accessibilityIdentifier("utilities-replace-page")
        }
        ToolGridSection(title: L10n.toolsAnnotate, systemImage: "highlighter",
                        storageKey: DocumentUtilitiesStorage.annotateExpanded, id: "utilities-section-annotate") {
            textMarkupButton(.highlight, title: L10n.toolsHighlightText, symbol: "highlighter", id: "editor-annotate")
            textMarkupButton(.underline, title: L10n.toolsUnderlineText, symbol: "underline", id: "editor-annotate-underline")
            textMarkupButton(.strikethrough, title: L10n.toolsStrikeText, symbol: "strikethrough", id: "editor-annotate-strikethrough")
            commentsButton
            UtilityToggleTile(title: L10n.toolsDraw, systemImage: "pencil.tip.crop.circle", isOn: $isMarkingUp,
                              id: "editor-markup")
                .disabled(model.selectedPage == nil)
            #if os(iOS)
            UtilityToggleTile(title: L10n.drawWithFinger, systemImage: "hand.draw", isOn: $isFingerDrawing,
                              id: "editor-finger-drawing")
            #endif
            signatureButton
            manageMarkupButton
        }
        ToolGridSection(title: L10n.toolsInsert, systemImage: "plus.rectangle.on.rectangle",
                        storageKey: DocumentUtilitiesStorage.insertExpanded, id: "utilities-section-insert") {
            Button { armText() } label: { Label(L10n.toolText, systemImage: "character.textbox") }
                .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
                .accessibilityIdentifier("utilities-insert-text")
            calloutButton
            Menu { insertImageItems } label: { Label(L10n.toolImage, systemImage: "photo") }
                .menuTile()
                .disabled(model.selectedPage == nil || model.isChangingNotebookPage || isLoadingPhoto)
                .accessibilityIdentifier("utilities-insert-image")
            shapeButton
            measureButton
            stampButton
            textStampButton
        }
        ToolGridSection(title: L10n.toolsProcess, systemImage: "gearshape.2",
                        storageKey: DocumentUtilitiesStorage.processExpanded, id: "utilities-section-process") {
            recognizeTextButton
            if !isNotebook {
                Button { openInspectorTool(.form) } label: {
                    Label(L10n.toolsFillForm, systemImage: "list.bullet.rectangle")
                }.accessibilityIdentifier("editor-fill-form")
            }
            compressButton
            convertButton
            compareButton
            attachmentsButton
            layersButton
            signaturesButton
            Button { finishThen { isShowingDetails = true } } label: {
                Label(L10n.detailsExtract, systemImage: "doc.text.magnifyingglass")
            }
            .disabled(model.selectedPage == nil)
            .accessibilityIdentifier("utilities-extract-details")
            Button { finishThen { isShowingCleanup = true } } label: {
                Label(L10n.cleanupButton, systemImage: "sparkles.rectangle.stack")
            }
            .disabled(model.pages.count < 2, because: L10n.utilitiesNeedsTwoPages)
            .accessibilityIdentifier("utilities-cleanup")
            Button { finishThen { openProTool(.redact) { isShowingRedact = true } } } label: {
                Label(L10n.redactTitle, systemImage: "eye.slash")
            }
            .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
            .proMark(.redact)
            .accessibilityIdentifier("utilities-redact")
            Button { finishThen { openProTool(.redact) { isShowingFindRedact = true } } } label: {
                Label(L10n.findRedactTitle, systemImage: "text.magnifyingglass")
            }
            .disabled(model.pages.isEmpty || model.isChangingNotebookPage)
            .proMark(.redact)
            .accessibilityIdentifier("utilities-find-redact")
        }
    }

    /// Document Tools while the document is read only (owner, 2026-12-03:
    /// "Yes, lock everything except reading"): only tools that leave it as
    /// it is. Compress and Convert make a new file from it, Compare reads it
    /// beside another, and Attachments, Layers and Signatures read what is
    /// in its PDFs (Layers' switches last only while it is open, and an
    /// attachment added to the library is a file of its own). Export stays
    /// at the foot.
    @ViewBuilder
    private var readingSections: some View {
        ToolGridSection(title: L10n.toolsProcess, systemImage: "gearshape.2",
                        storageKey: DocumentUtilitiesStorage.processExpanded, id: "utilities-section-process") {
            compressButton
            convertButton
            compareButton
            attachmentsButton
            layersButton
            signaturesButton
        }
    }

    private var compressButton: some View {
        Button { finishThen { openProTool(.compress) { isShowingCompress = true } } } label: {
            Label(L10n.toolsCompress, systemImage: "arrow.down.right.and.arrow.up.left")
        }
        .disabled(model.pages.isEmpty)
        .proMark(.compress)
        .accessibilityIdentifier("utilities-compress")
    }

    private var convertButton: some View {
        Button { finishThen { exportFormat = .docx; isShowingExport = true } } label: {
            Label(L10n.toolsConvert, systemImage: "doc.text")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("utilities-convert")
    }

    private var compareButton: some View {
        Button { finishThen { isShowingCompare = true } } label: {
            Label(L10n.compareTitle, systemImage: "rectangle.split.2x1")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("utilities-compare")
    }

    private func textMarkupButton(_ style: TextMarkupStyle, title: String, symbol: String, id: String) -> some View {
        Button { annotationStyle = style; annotationPage = model.selectedPage } label: {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
        }
        .disabled(model.selectedPage == nil || model.isRecognizing)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var insertImageItems: some View {
        let actions = imageToolActions
        if let camera = actions.camera {
            Button(action: camera) { Label(L10n.takePhoto, systemImage: "camera") }
                .disabled(!actions.cameraSupported)
        }
        Button(action: actions.photos) { Label(L10n.importPhotos, systemImage: "photo.on.rectangle") }
        Button(action: actions.files) { Label(L10n.importFiles, systemImage: "folder") }
    }

    private func runSplit() {
        finishThen {
            pageToolBusy = true
            Task {
                defer { pageToolBusy = false }
                if let count = await model.split() { splitCount = count }
            }
        }
    }

    /// What a thumbnail's menu does. Each action first makes that page the
    /// current one, because the document's page operations act on the current
    /// page — and the reader should see the page that is about to change.
    private var pageGalleryActions: PageGalleryActions {
        func onPage(_ id: PageID, _ work: @escaping () async -> Void) {
            Task {
                guard await finishForAction(), model.pages.contains(where: { $0.id == id }) else { return }
                model.selectedPageID = id
                await work()
            }
        }
        return PageGalleryActions(
            select: { id in
                Task { if await textSession.finish(undoManager: undoManager) { model.selectedPageID = id } }
            },
            move: { id, delta in onPage(id) { await model.moveSelected(by: delta, undoManager: undoManager) } },
            reorder: { id, target in
                guard let from = model.pages.firstIndex(where: { $0.id == id }), from != target else { return }
                onPage(id) {
                    // movePages counts the moved page in its destination, as a List does.
                    await model.movePages(from: [from], to: target > from ? target + 1 : target, undoManager: undoManager)
                }
            },
            duplicate: { id in
                onPage(id) {
                    do { try await model.duplicateSelectedPage(undoManager: undoManager) }
                    catch { model.presentedError = .saveFailed() }
                }
            },
            rotate: { id, clockwise in onPage(id) { await model.rotate(clockwise: clockwise, undoManager: undoManager) } },
            delete: { id in onPage(id) { await model.deleteSelectedPage(undoManager: undoManager) } },
            export: { id in onPage(id) { isShowingExport = true } })
    }

    private func openInspectorTool(_ tool: InspectorTool) {
        finishThen {
            switch tool {
            case .signature(let page):
                if let retainedState {
                    if retainedState.signatureDrafts[page.id] == nil { retainedState.signatureDrafts[page.id] = SignatureDraft(model: model, page: page) }
                } else if signatureDrafts[page.id] == nil { signatureDrafts[page.id] = SignatureDraft(model: model, page: page) }
            case .form:
                if let retainedState {
                    if retainedState.formSession == nil { retainedState.formSession = PDFFormSession(itemID: model.itemID, library: model.session) }
                } else if formSession == nil { formSession = PDFFormSession(itemID: model.itemID, library: model.session) }
            case .pages, .ocr: break
            }
            if usesPDFToolsSidebar {
                inspectorTool = tool
                isShowingPDFTools = true
            } else {
                switch tool {
                case .signature(let page): signaturePage = page
                case .form: isShowingPDFForm = true
                case .pages: isShowingPageOrganizer = true
                case .ocr: isShowingOCR = true
                }
            }
        }
    }

    /// A separate evaluation boundary keeps the large editor value off the
    /// iPad debug-build stack, just like NotebookToolbar.
    private struct PDFToolsSidebar: View {
        let editor: DocumentView

        var body: some View {
            Group {
                if editor.isShowingExport && editor.usesPDFToolsSidebar {
                    ExportLoader(itemID: editor.model.itemID, currentPageID: editor.model.selectedPageID,
                                 initialFormat: editor.exportFormat, isEmbedded: true,
                                 onClose: { editor.isShowingExport = false })
                } else if editor.isShowingCompress && editor.usesPDFToolsSidebar {
                    CompressSheet(itemID: editor.model.itemID, isEmbedded: true,
                                  onClose: { editor.isShowingCompress = false })
                } else {
                    inspectorContents
                }
            }
        }

        private var inspectorContents: some View {
            Group {
                // Signing, filling, organising and recognising all write:
                // read only, the list of reading tools stands in for them.
                switch editor.model.isReadOnly ? nil : editor.inspectorTool {
                case .signature(let page):
                    SignatureSheet(model: editor.model, page: page, undoManager: editor.undoManager,
                                   isEmbedded: true, onClose: { editor.clearSignatureDraft(page.id); editor.inspectorTool = nil },
                                   beforeAction: { await editor.finishTextForPanelAction() },
                                   retainedDraft: editor.retainedState?.signatureDrafts[page.id] ?? editor.signatureDrafts[page.id])
                        .id(page.id)
                case .form:
                    PDFFormSheet(model: editor.model, isEmbedded: true,
                                 onClose: { editor.clearFormDraft(); editor.inspectorTool = nil },
                                 beforeAction: { await editor.finishTextForPanelAction() },
                                 retainedSession: editor.retainedState?.formSession ?? editor.formSession) { editor.armText() }
                                 findFields: { editor.startFillingFields() }
                case .pages:
                    DocumentPagesSheet(model: editor.model, undoManager: editor.undoManager,
                                       isEmbedded: true, onClose: { editor.inspectorTool = nil },
                                       beforeAction: { await editor.finishTextForPanelAction() },
                                       onBusyChange: { editor.pageToolBusy = $0; editor.retainedState?.pageToolBusy = $0 })
                case .ocr:
                    OCRPanel(model: editor.model, undoManager: editor.undoManager, isEmbedded: true,
                             onClose: { editor.inspectorTool = nil },
                             beforeAction: { await editor.finishTextForPanelAction() })
                case nil:
                    toolList
                }
            }
        }

        private var toolList: some View {
            DocumentUtilitiesSidebar(model: editor.model, canClose: !editor.isToolBusy,
                                     compactHeader: !editor.usesPDFToolsSidebar,
                                     subtitle: editor.isNotebook ? nil : L10n.documentUtilitiesSubtitle,
                                     close: { editor.closeUtilities() },
                                     pageActions: editor.pageGalleryActions) {
                if !editor.model.isReadOnly { editor.utilitiesPagesRow }
            } sections: {
                if editor.model.isReadOnly {
                    editor.readingSections
                } else {
                    editor.utilitiesSections.disabled(editor.textSession.isSelected)
                }
            } footer: {
                UtilitiesExportButton { editor.finishThen { editor.isShowingExport = true } }
                    .disabled(editor.model.pages.isEmpty || editor.textSession.isSelected)
            }
        }
    }

    private struct PDFToolRowStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.app(.body))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .foregroundStyle(configuration.role == .destructive ? Theme.danger : Theme.primaryText)
                .background(configuration.isPressed ? Theme.selection : Theme.surface,
                            in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
                .opacity(isEnabled ? 1 : 0.45)
        }
    }

    /// The lower floating bar: how the page is viewed, and nothing else.
    ///
    /// Zoom out, fit, zoom in; then whether a touch draws or moves the page;
    /// then display settings and the zoom in force. It used to show the armed
    /// tool's own icon as well — a second Lasso button under the first — and
    /// a row of colour swatches; tools and their colours live in the toolbar
    /// above and its panels now.
    /// On a phone undo and redo live in the palette, whose page controls have
    /// nothing to act on once a notebook's last page is deleted. Undo must
    /// still be there to bring that page back (2026-11-21).
    private var emptyNotebookHistory: some View {
        HStack(spacing: 8) {
            NotebookHistoryActions(undoManager: undoManager, busy: model.isChangingNotebookPage,
                                   historyRevision: model.historyRevision,
                                   beforeAction: { await textSession.finish(undoManager: undoManager) })
                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Theme.canvas)
    }

    private var studioPalette: some View {
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // On a phone, undo and redo stay down here under the thumb.
                // Wider windows have them at the end of the main toolbar.
                if isCompact && !model.isReadOnly {
                    NotebookHistoryActions(undoManager: undoManager, busy: model.isChangingNotebookPage,
                                           historyRevision: model.historyRevision,
                                           beforeAction: { await textSession.finish(undoManager: undoManager) })
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
                ViewportZoomControls(zoom: $zoom, showSettings: { isShowingDisplaySettings = true })
                barDivider
                pageStepper
                barDivider
                if !model.isReadOnly {
                Button { isMarkingUp.toggle() } label: {
                    Image(systemName: "hand.draw").font(.system(size: 18))
                        .foregroundStyle(isMarkingUp ? Color.white : EditorChrome.navy)
                        .frame(width: 38, height: 38)
                        .background { if isMarkingUp { Circle().fill(EditorChrome.selection) } }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.displayDrawingMode)
                .accessibilityValue(isMarkingUp ? L10n.selectionOn : L10n.selectionOff)
                .accessibilityIdentifier("studio-drawing-toggle")
                .help(L10n.displayDrawingMode)
                #if os(iOS)
                zoomWindowToggle
                #endif
                }
                Button { isShowingDisplaySettings = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 17)).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.displaySettings)
                .accessibilityIdentifier("studio-tool-settings")
                .help(L10n.displaySettings)
                .popover(isPresented: $isShowingDisplaySettings, arrowEdge: .bottom) {
                    DisplaySettingsPopover(zoom: $zoom, fingerDrawing: $isFingerDrawing, nightMode: $isNightMode,
                                           // Two pages need the width: not on a phone, and a
                                           // notebook scrolls its pages in one column.
                                           twoPages: isCompact || isNotebook ? nil : $isTwoPages,
                                           coverAlone: isCompact || isNotebook ? nil : $isCoverAlone,
                                           fitWidth: isCompact ? nil : { fitWidthRequest += 1 },
                                           close: { isShowingDisplaySettings = false })
                        .presentationCompactAdaptation(.sheet)
                        .presentationDetents([.medium])
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .buttonStyle(.plain).foregroundStyle(EditorChrome.navy)
        .editorFloatingSurface(radius: 30)
        .frame(maxWidth: 620)
        .padding(12)
    }

    #if os(iOS)
    /// Opens or closes the zoom window. Opening it takes up the pen when no
    /// writing tool is in hand, since the window is for writing.
    private var zoomWindowToggle: some View {
        Button {
            isShowingZoomWindow.toggle()
            if isShowingZoomWindow {
                isMarkingUp = true
                if ![.pen, .highlighter, .eraser].contains(inkTool) { inkTool = .pen }
            }
        } label: {
            Image(systemName: "rectangle.and.pencil.and.ellipsis").font(.system(size: 17))
                .foregroundStyle(isShowingZoomWindow ? Color.white : EditorChrome.navy)
                .frame(width: 38, height: 38)
                .background { if isShowingZoomWindow { Circle().fill(EditorChrome.selection) } }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.zoomWindow)
        .accessibilityValue(isShowingZoomWindow ? L10n.selectionOn : L10n.selectionOff)
        .accessibilityIdentifier("studio-zoom-window")
        .help(L10n.zoomWindow)
    }
    #endif

    private var barDivider: some View {
        Rectangle().fill(EditorChrome.border).frame(width: 1, height: 24).accessibilityHidden(true)
    }

    /// Previous page, "3 / 12", next page. Goes through the same path as a
    /// thumbnail tap, so a text box being edited is saved first.
    /// The page `delta` steps away, or nil past either end. In two-page view
    /// a step is a spread, as in Acrobat.
    private func pageTarget(_ delta: Int) -> PageID? {
        if isTwoPages && !isCompact && !isNotebook, let id = model.selectedPageID {
            return TwoPageView.step(from: id, by: delta, in: model.pages, coverAlone: isCoverAlone)
        }
        let target = (model.selectedIndex ?? 0) + delta
        return model.pages.indices.contains(target) ? model.pages[target].id : nil
    }

    /// The page stepper's arrows, and a swipe across the page on iPhone and
    /// iPad (`PageViewer.swipeToTurn`).
    private func turnPage(_ delta: Int) {
        guard let id = pageTarget(delta) else { return }
        Task { if await textSession.finish(undoManager: undoManager) { model.selectedPageID = id } }
    }

    private var pageStepper: some View {
        let index = model.selectedIndex ?? 0
        let count = model.pages.count
        func target(_ delta: Int) -> PageID? { pageTarget(delta) }
        func go(_ delta: Int) { turnPage(delta) }
        return HStack(spacing: 0) {
            Button { go(-1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .disabled(target(-1) == nil)
            .accessibilityLabel(L10n.pagePrevious)
            .accessibilityIdentifier("editor-page-previous")
            .help(L10n.pagePrevious)
            Text(verbatim: L10n.pageCounter(index + 1, max(count, 1)))
                .font(.app(.subheadline).weight(.medium).monospacedDigit())
                .lineLimit(1).fixedSize()
                .frame(minWidth: 44)
                .accessibilityLabel(L10n.pageLabel(index + 1, of: max(count, 1)))
                .accessibilityIdentifier("editor-page-counter")
            Button { go(1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .disabled(target(1) == nil)
            .accessibilityLabel(L10n.pageNext)
            .accessibilityIdentifier("editor-page-next")
            .help(L10n.pageNext)
        }
    }

    /// A labeled Export button, then everything else in ⋯.
    @ViewBuilder
    private var trailingActions: some View {
        exportButton
            .labelStyle(.titleAndIcon)
        Menu {
            NotebookHistoryActions(undoManager: undoManager, busy: model.isChangingNotebookPage,
                                   historyRevision: model.historyRevision,
                                       beforeAction: { await textSession.finish(undoManager: undoManager) })
            Divider()
            addPagesItems
            Divider()
            recognizeTextButton
            annotateTextButton
            manageMarkupButton
            shapeButton
            measureButton
            stampButton
            textStampButton
            textBoxButton
            calloutButton
            imageButton
            commentsButton
            Divider()
            outlineButton
            attachmentsButton
            layersButton
            signaturesButton
            deleteButton
        } label: {
            Label(L10n.more, systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("editor-more")
    }

    @ViewBuilder
    private var recognizeTextButton: some View {
        if let progress = model.recognitionProgress {
            Text(L10n.recognizeProgress(min(progress.done + 1, max(progress.total, 1)), max(progress.total, 1)))
        } else {
            Button {
                openInspectorTool(.ocr)
            } label: {
                Label(L10n.recognizeText, systemImage: "text.viewfinder")
            }
            .disabled(model.pages.isEmpty)
            .accessibilityIdentifier("editor-recognize")
        }
    }

    private var annotateTextButton: some View {
        Button { annotationStyle = .highlight; annotationPage = model.selectedPage } label: {
            Label(L10n.annotateText, systemImage: "highlighter")
        }
        .disabled(model.selectedPage == nil || model.isRecognizing)
        .accessibilityIdentifier("editor-annotate")
    }

    private var stampButton: some View {
        Button { stampPage = model.selectedPage } label: {
            Label(L10n.stampTitle, systemImage: "checkmark.circle")
        }
        .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
        .accessibilityIdentifier("editor-stamps")
    }

    /// Approved, Paid, a saved stamp or one's own words, as an editable text box.
    private var textStampButton: some View {
        Button { textStampPage = model.selectedPage } label: {
            Label(L10n.textStampTitle, systemImage: "checkmark.seal")
        }
        .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
        .accessibilityIdentifier("editor-text-stamps")
    }

    private var measureButton: some View {
        Button {
            finishThen {
                isMarkingUp = false
                // On a phone the tools are a drawer over the page; get it out of the way.
                if !usesPDFToolsSidebar { isShowingPDFTools = false }
                isMeasuring = true
            }
        } label: {
            Label(L10n.measure, systemImage: "ruler")
        }
        .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
        .accessibilityIdentifier("utilities-measure")
    }

    private var shapeButton: some View {
        Button { isMarkingUp = false; shapePage = model.selectedPage } label: {
            Label(L10n.shapeTitle, systemImage: "square.on.circle")
        }
        .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
        .accessibilityIdentifier("editor-shapes")
    }

    /// Reads a picked image and places it on the selected page.
    ///
    /// A method rather than a closure in the body: the type-checker gave up on
    /// that expression once this was inlined in the modifier chain.
    private func insertPickedImage(_ result: Result<URL, Error>) {
        guard case .success(let url) = result, let page = model.selectedPage else { return }
        Task {
            guard let importer = importModel.environment?.importer,
                  let data = try? importer.loadData(.file(url)) else {
                importModel.reportPickerFailure()
                return
            }
            try? await model.addImage(data, named: url.lastPathComponent, to: page,
                                      undoManager: undoManager)
        }
    }

    private var imageButton: some View {
        Menu {
            #if os(iOS)
            Button {
                guard let page = model.selectedPage else { return }
                isMarkingUp = false
                isLoadingPhoto = true
                Task {
                    defer { isLoadingPhoto = false }
                    guard await PhotoCameraView.requestAccess() else {
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle,
                                                             message: L10n.photoCameraPermission)
                        return
                    }
                    photoCameraPage = page
                }
            } label: {
                Label(L10n.takePhoto, systemImage: "camera")
            }
            .disabled(!PhotoCameraView.isSupported)
            .accessibilityIdentifier("editor-image-camera")
            .accessibilityValue(PhotoCameraView.isSupported ? L10n.takePhoto : L10n.scanUnsupported)
            #endif
            Button {
                isMarkingUp = false
                selectedPhoto = nil
                photoTargetPage = model.selectedPage
                isShowingPhotoPicker = true
            } label: {
                Label(L10n.importPhotos, systemImage: "photo.on.rectangle")
            }
            .accessibilityIdentifier("editor-image-photos")
            Button { isMarkingUp = false; isShowingImagePicker = true } label: {
                Label(L10n.importFiles, systemImage: "folder")
            }
            .accessibilityIdentifier("editor-image-files")
        } label: {
            NotebookToolFace(kind: .image).accessibilityLabel(L10n.insertImage)
        }
        .disabled(model.selectedPage == nil || model.isChangingNotebookPage || isLoadingPhoto)
        .accessibilityIdentifier("editor-insert-image")
        .accessibilityLabel(L10n.insertImage)
        .help(L10n.insertImage)
    }

    private var textBoxButton: some View {
        Button { armText() } label: {
            NotebookToolFace(kind: .text, selected: textSession.isPlacing || textSession.isSelected)
        }
        .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
        .accessibilityIdentifier("editor-text-box")
        .accessibilityLabel(L10n.textBox)
        .help(L10n.textBox)
        .background(!isNotebook && (textSession.isPlacing || textSession.isSelected) ? Theme.selection : .clear,
                    in: RoundedRectangle(cornerRadius: 16))
        .accessibilityValue(textSession.isPlacing || textSession.isSelected ? L10n.selectionOn : L10n.selectionOff)
    }

    /// Outlines the blanks of the page being read, to fill them in. Filling a
    /// form is Pro, as Fill Form is.
    private func startFillingFields() {
        openProTool(.forms) {
            finishThen {
                isMarkingUp = false
                // On a phone the tools are a drawer over the page; get it out of the way.
                if !usesPDFToolsSidebar { isShowingPDFTools = false }
                isFillingFields = true
            }
        }
    }

    private func armText() {
        Task {
            guard await finishForAction() else { return }
            isMarkingUp = false
            textSession.placesCallout = false
            textSession.isPlacing = true
        }
    }

    /// The next tap on the page is the spot a callout points at; its words
    /// open beside it.
    private func armCallout() {
        Task {
            guard await finishForAction() else { return }
            isMarkingUp = false
            // On a phone the tools are a drawer over the page; get it out of the way.
            if !usesPDFToolsSidebar { isShowingPDFTools = false }
            textSession.placesCallout = true
            textSession.isPlacing = true
        }
    }

    private var calloutButton: some View {
        Button { armCallout() } label: { Label(L10n.calloutTitle, systemImage: "bubble.middle.bottom") }
            .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
            .accessibilityIdentifier("utilities-insert-callout")
    }

    private var attachmentsButton: some View {
        Button { finishThen { isShowingAttachments = true } } label: {
            Label(L10n.attachmentsTitle, systemImage: "paperclip")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("utilities-attachments")
    }

    private var layersButton: some View {
        Button { finishThen { isShowingLayers = true } } label: {
            Label(L10n.layersTitle, systemImage: "square.3.layers.3d")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("utilities-layers")
    }

    private var signaturesButton: some View {
        Button { finishThen { isShowingSignatures = true } } label: {
            Label(L10n.signaturesTitle, systemImage: "checkmark.shield")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("utilities-signatures")
    }

    private var outlineButton: some View {
        Button { isShowingOutline = true } label: {
            Label(L10n.outline, systemImage: "list.bullet.indent")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("editor-outline")
    }

    private var commentsButton: some View {
        Button { commentsPage = model.selectedPage } label: {
            Label(L10n.comments, systemImage: "text.bubble")
        }
        .disabled(model.selectedPage == nil || model.isChangingNotebookPage)
        .accessibilityIdentifier("editor-comments")
    }

    private var manageMarkupButton: some View {
        Button { managedMarkupPage = model.selectedPage } label: {
            Label(L10n.manageMarkup, systemImage: "pencil.and.outline")
        }
        .disabled(model.selectedPage == nil)
        .accessibilityIdentifier("editor-manage-markup")
    }

    #if os(iOS)
    private var compactTools: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) { compactToolButtons }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) { compactToolButtons }
            }
        }
        .labelStyle(EditorToolLabelStyle())
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: Theme.paperShadow, radius: 10, y: 3)
        .padding(10).background(Theme.libraryBackground)
    }

    @ViewBuilder
    private var compactToolButtons: some View {
        cropButton
        rotateMenu
        Button {
            withAnimation(.snappy) { isShowingFilterStrip.toggle() }
        } label: {
            Label(L10n.filter, systemImage: "camera.filters")
        }
        .disabled(model.selectedPage == nil)
        .accessibilityValue(isShowingFilterStrip ? L10n.selectedPage : "")
        .accessibilityAddTraits(isShowingFilterStrip ? .isSelected : [])
        .accessibilityIdentifier("editor-filter")
        Button { isShowingAdjustments = true } label: {
            Label(L10n.adjustments, systemImage: "sparkles")
        }.popover(isPresented: $isShowingAdjustments) {
            AdjustmentsPanel(model: model, undoManager: undoManager)
                .presentationCompactAdaptation(.sheet)
        }
        .accessibilityIdentifier("editor-adjustments")
        recognizeTextButton
        Menu {
            Button { openInspectorTool(.pages) } label: {
                Label(L10n.pages, systemImage: "square.grid.2x2")
            }.accessibilityIdentifier("editor-pages")
            NotebookHistoryActions(undoManager: undoManager, busy: model.isChangingNotebookPage,
                                   historyRevision: model.historyRevision,
                                       beforeAction: { await textSession.finish(undoManager: undoManager) })
            Divider()
            recognizeTextButton
            annotateTextButton
            manageMarkupButton
            shapeButton
            measureButton
            stampButton
            textStampButton
            textBoxButton
            calloutButton
            imageButton
            commentsButton
            Divider()
            outlineButton
            attachmentsButton
            layersButton
            signaturesButton
            deleteButton
        } label: {
            Label(L10n.more, systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("editor-more")
    }

    /// Live previews of the selected page in each filter, then Adjustments
    /// and Revert. Only real filters appear (no invented presets).
    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                if let page = model.selectedPage {
                    ForEach([PageFilter.original, .grayscale, .blackAndWhite], id: \.self) { filter in
                        filterPreview(page, filter)
                    }
                }
                Divider().frame(height: 72)
                VStack(spacing: 8) {
                    // The always-present compact toolbar owns presentation.
                    Button(L10n.adjustments) { isShowingAdjustments = true }
                    Button(L10n.revertToOriginal) {
                        Task { await model.revertToOriginal(undoManager: undoManager) }
                    }
                    .disabled(model.selectedPage?.transform == .identity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.app(.caption).weight(.medium))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Theme.surface)
        .overlay(alignment: .top) { Divider() }
        .accessibilityIdentifier("filter-strip")
    }

    private func filterPreview(_ page: Page, _ filter: PageFilter) -> some View {
        let isSelected = page.transform.filter == filter
        var preview = page
        preview.transform.filter = filter
        return Button {
            Task { await model.setFilter(filter, undoManager: undoManager) }
        } label: {
            VStack(spacing: 4) {
                PageImageView(page: preview, pixelSize: 180)
                    .frame(width: 56, height: 72)
                    .overlay {
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 2)
                    }
                Text(filter.title)
                    .font(.app(.caption2).weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.accent : .primary)
                    .fixedSize()
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(filter.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("filter-\(filter)")
    }
    #endif

    private var rotateMenu: some View {
        Menu {
            rotateLeftButton
            rotateRightButton
        } label: {
            Label(L10n.rotate, systemImage: "rotate.right")
        }
        .disabled(model.selectedPage == nil)
        .accessibilityIdentifier("utilities-rotate")
    }

    private var rotateLeftButton: some View {
        Button {
            Task { await model.rotate(clockwise: false, undoManager: undoManager) }
        } label: {
            Label(L10n.rotateLeft, systemImage: "rotate.left")
        }
        .disabled(model.selectedPage == nil)
    }

    private var rotateRightButton: some View {
        Button {
            Task { await model.rotate(clockwise: true, undoManager: undoManager) }
        } label: {
            Label(L10n.rotateRight, systemImage: "rotate.right")
        }
        .disabled(model.selectedPage == nil)
    }

    private var cropButton: some View {
        Button {
            isShowingCrop = true
        } label: {
            Label(L10n.crop, systemImage: "crop")
        }
        .disabled(model.selectedPage == nil)
        .accessibilityIdentifier("editor-crop")
    }

    private var filterMenu: some View {
        Menu {
            Picker(L10n.filter, selection: filterBinding) {
                Text(L10n.filterOriginal).tag(PageFilter.original)
                Text(L10n.filterGrayscale).tag(PageFilter.grayscale)
                Text(L10n.filterBlackAndWhite).tag(PageFilter.blackAndWhite)
            }
            .pickerStyle(.inline)
            Divider()
            Button(L10n.adjustments) { isShowingAdjustments = true }
            Button(L10n.revertToOriginal) {
                Task { await model.revertToOriginal(undoManager: undoManager) }
            }
            .disabled(model.selectedPage?.transform == .identity)
        } label: {
            Label(L10n.filter, systemImage: "camera.filters")
        }
        .disabled(model.selectedPage == nil)
        .accessibilityIdentifier("utilities-filter")
        .popover(isPresented: $isShowingAdjustments) {
            AdjustmentsPanel(model: model, undoManager: undoManager)
                .presentationCompactAdaptation(.sheet)
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            Task { await model.deleteSelectedPage(undoManager: undoManager) }
        } label: {
            Label(L10n.deletePage, systemImage: "trash")
        }
        .disabled(model.selectedPage == nil)
        .accessibilityIdentifier("editor-delete-page")
    }

    /// Add pages (camera on iPhone/iPad, files everywhere) or replace the
    /// selected page with a new capture.
    private var addPagesButton: some View {
        addPagesMenu {
            Label(L10n.addOrReplacePages, systemImage: "doc.badge.plus")
        }
    }

    private func addPagesMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu { addOnlyItems } label: { label() }
            .accessibilityIdentifier("editor-add-pages")
    }

    @ViewBuilder
    private var addOnlyItems: some View {
        if model.item?.kind == .notebook {
            Button {
                let template: PageTemplate
                if case .template(let paper) = model.selectedPage?.content { template = paper }
                else { template = .blank }
                notebookPageRequest = NotebookPageRequest(after: model.selectedPageID, template: template)
            } label: {
                Label(L10n.addNotebookPage, systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("editor-add-notebook-page")
            .disabled(model.isChangingNotebookPage)
        }
        #if os(iOS)
        Button {
            cameraPurpose = .add
        } label: {
            Label(L10n.scanPages, systemImage: "doc.viewfinder")
        }
        .disabled(!DocumentCameraView.isSupported)
        #endif
        Button {
            openFilePicker(.add)
        } label: {
            Label(L10n.addPages, systemImage: "doc.badge.plus")
        }
    }

    /// Everything that adds pages and everything that replaces one, for the
    /// menus that offer both.
    @ViewBuilder
    private var addPagesItems: some View {
        addOnlyItems
        if !isNotebook { Divider() }
        replacePageItems
    }

    @ViewBuilder
    private var replacePageItems: some View {
        #if os(iOS)
        Button {
            cameraPurpose = .replace
        } label: {
            Label(L10n.rescanPage, systemImage: "arrow.triangle.2.circlepath.camera")
        }
        .disabled(!DocumentCameraView.isSupported || model.selectedPage == nil)
        #endif
        Button {
            openFilePicker(.replace)
        } label: {
            Label(L10n.replacePageWithFile, systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard")
        }
        .disabled(model.selectedPage == nil)
    }

    private func openFilePicker(_ purpose: PageSourcePurpose) {
        filePurpose = purpose
        isShowingFilePicker = true
    }

    private var exportButton: some View {
        Button {
            Task { if await textSession.finish(undoManager: undoManager) { isShowingExport = true } }
        } label: {
            Label(L10n.export, systemImage: "square.and.arrow.up")
        }
        .disabled(model.pages.isEmpty)
        .accessibilityIdentifier("editor-export")
    }

    private var filterBinding: Binding<PageFilter> {
        Binding(
            get: { model.selectedPage?.transform.filter ?? .original },
            set: { filter in Task { await model.setFilter(filter, undoManager: undoManager) } }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.presentedError != nil }, set: { if !$0 { model.presentedError = nil } })
    }

    private var importErrorBinding: Binding<Bool> {
        Binding(get: { importModel.presentedError != nil }, set: { if !$0 { importModel.presentedError = nil } })
    }
}

/// Text stays visible below each tool on phones. At larger type sizes the
/// row scrolls instead of squeezing the translated labels into tiny targets.
private struct EditorToolLabelStyle: LabelStyle {
    var minimumWidth: CGFloat = 60
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 6) {
            configuration.icon.font(.app(.title3)).frame(height: 24)
            configuration.title.font(.app(.caption2).weight(.medium)).fixedSize(horizontal: true, vertical: false)
        }
        .frame(minWidth: minimumWidth, minHeight: 48)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// What a picked file or camera capture is for.
enum PageSourcePurpose: Hashable, Identifiable {
    case add
    case replace
    var id: Self { self }
}

private struct NotebookPageFrames: PreferenceKey {
    static let defaultValue: [PageID: CGRect] = [:]
    static func reduce(value: inout [PageID: CGRect], nextValue: () -> [PageID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// Notebook pages share one lazy scrolling canvas; PDFs retain selected-page viewing.
/// Pages are fitted to the available space and zoomable with
/// buttons/keyboard (Mac, iPad) or a pinch (trackpad, touch).
private struct PageViewer: View {
    @Bindable var model: DocumentModel
    @Bindable var textSession: InlineTextSession
    @Binding var zoom: CGFloat
    let showsZoomButtons: Bool
    var isMarkingUp = false
    var fingerDrawing = false
    var undoManager: UndoManager?
    var inkTool: MacMarkupTool = .pen
    /// The toolbar's settings as they stand: colour, width, pen, eraser and
    /// lasso choices all come from here, so there is one place they are read.
    var tools = EditorToolSettings()
    var usesStudioTools = false
    var selectAllRequest = 0
    var fitWidthRequest = 0
    var onLeaveSelection: () -> Void = {}
    var appendNotebookPage: ((PageID) -> Void)? = nil
    var canAppendNotebookPage = false
    /// Find in document, when the editor has it. Its hits are drawn over the page.
    var find: DocumentFind? = nil
    /// The words selected on the page, when the editor lets them be.
    var textSelection: PageTextSelectionModel? = nil
    /// Two-page view: the page being read and the one beside it, side by
    /// side. Only where the editor asks for it (wide enough, a document).
    var twoPages = false
    var coverAlone = false
    /// Whether the zoom window is open; its strip's close button shuts it.
    var zoomWindowShown: Binding<Bool> = .constant(false)
    /// Whether measuring is on; the measure bar's Done turns it off.
    var measuring: Binding<Bool> = .constant(false)
    /// Whether the page's blanks are outlined to fill; the bar's Done turns it off.
    var fillingFields: Binding<Bool> = .constant(false)
    /// Turns a document's page by a step (the stepper's); nil for notebooks,
    /// which scroll.
    var turnPage: ((Int) -> Void)? = nil
    @State private var zoomWindow = ZoomWindowState()

    /// The zoom window shows while it is open, a page is being written on,
    /// and a tool that writes or erases is in hand.
    private var showsZoomWindow: Bool {
        #if os(iOS)
        zoomWindowShown.wrappedValue && isMarkingUp && [.pen, .highlighter, .eraser].contains(inkTool)
        #else
        false
        #endif
    }

    /// Whether a page pan should demand two fingers. Kept out of the body so
    /// the rule is named once and the type-checker is not asked to infer it
    /// inside an already-large expression. See `PageScrollTouchPolicy`.
    private var pageNeedsTwoFingers: Bool {
        PageScrollTouchPolicy.requiresTwoFingers(markingUp: isMarkingUp, tool: inkTool, fingerDrawing: fingerDrawing)
    }

    /// Whether the rendered page includes the ink already saved on it.
    ///
    /// On iOS the canvas is PencilKit, which draws every stroke itself, so the
    /// page underneath leaves ink out to avoid drawing it twice. The Mac
    /// canvas previews **only the stroke being drawn** — so the page has to
    /// keep drawing the saved ones, or a finished stroke vanishes the instant
    /// the pointer comes up. It did exactly that until this was separated.
    private var pageShowsInk: Bool {
        #if os(macOS)
        true
        #else
        !isMarkingUp || inkTool == .lasso || inkTool == .shape
        #endif
    }

    /// The ink the freehand canvas should hold for a page.
    ///
    /// Normally all of it. With the eraser limited to handwriting or to
    /// highlights, only that kind: PencilKit erases whatever is on its canvas,
    /// so the way to protect a stroke from it is not to put the stroke there.
    private func canvasObjects(on page: Page) -> [PageObject] {
        let objects = model.selectedPageObjects.filter { $0.pageID == page.id }
        guard inkTool == .eraser, tools.eraserTarget != .all else { return objects }
        return tools.eraserTarget.erasable(in: objects)
    }

    /// iOS only: the ink the canvas was not given has to be drawn by the page
    /// underneath instead, or it would vanish while the eraser was in hand.
    private func pageDrawsProtectedInk(on page: Page) -> Bool {
        #if os(iOS)
        isMarkingUp && inkTool == .eraser && tools.eraserTarget != .all
        #else
        false
        #endif
    }
    @Environment(\.displayScale) private var displayScale
    @Environment(\.pageNightMode) private var isNight
    @Environment(\.readAloud) private var readAloud
    @State private var pinchBase: CGFloat?
    @State private var selectedMark: PageObjectID?
    @State private var pageFrame: CGRect = .zero
    @State private var lassoHiddenIDs: Set<PageObjectID> = []
    /// Tape strips tapped open while reading. Never saved: a document opens
    /// with its tape down.
    @State private var revealedTape: Set<PageObjectID> = []
    /// What the lasso holds. Its links' badges stand down meanwhile: the
    /// selection bar sits where they would, and ⋯ offers Edit Link….
    @State private var lassoSelectedIDs: Set<PageObjectID> = []

    static let zoomSteps = PageZoom.steps

    @State private var scrollSelection: PageID?
    @State private var jumpTarget: PageID?
    @State private var isSelectingVisiblePage = false
    @State private var hasPositionedInitialPage = false
    /// The viewport's width when the visible page was last worked out, and a
    /// counter that asks for the current page to be brought back to centre.
    @State private var lastViewportWidth: CGFloat = 0
    @State private var recenterRequest = 0
    private var isContinuous: Bool { model.item?.kind == .notebook }

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(spacing: isContinuous ? 20 : 0) {
                        if usesSpreads {
                            spreadSurface(in: proxy)
                        } else {
                        ForEach(isContinuous ? model.pages : model.selectedPage.map { [$0] } ?? []) { page in
                            pageSurface(page, in: proxy)
                                .background {
                                    GeometryReader { paper in
                                        Color.clear.preference(key: NotebookPageFrames.self,
                                            value: [page.id: paper.frame(in: .global)])
                                    }
                                }
                                .frame(minWidth: proxy.size.width,
                                       minHeight: isContinuous && page.id != model.pages.last?.id ? nil : proxy.size.height)
                                .id(page.id)
                        }
                        }
                        if let page = model.pages.last, let appendNotebookPage, isContinuous {
                        Button { appendNotebookPage(page.id) } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                Text(L10n.notebookScrollAdd).multilineTextAlignment(.center)
                            }
                            .font(.app(.callout)).padding(16)
                            .frame(maxWidth: .infinity, minHeight: 112)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(Theme.accent)
                        .disabled(!canAppendNotebookPage)
                        .accessibilityLabel(L10n.addNotebookPage)
                        .accessibilityHint(L10n.notebookScrollAdd)
                        .accessibilityIdentifier("notebook-scroll-add")
                        .background {
                            NotebookScrollAppendObserver(enabled: canAppendNotebookPage) { appendNotebookPage(page.id) }
                        }
                        }
                    }
                    .padding(.vertical, isContinuous ? 16 : 0)
                    #if os(iOS)
                    .background {
                        PagePinchZoom(zoom: $zoom)
                        if showsZoomWindow { ZoomWindowFollower(state: zoomWindow, reader: reader) }
                    }
                    .background {
                        // On a phone too: without it the one finger that
                        // lassoes also scrolled the notebook, so the page
                        // moved under the loop and it caught too little
                        // (2026-11-21). See `PageScrollTouchPolicy`.
                        if isContinuous {
                            NotebookTouchScrolling(requiresTwoFingers: pageNeedsTwoFingers)
                        }
                    }
                    #endif
                }
                .accessibilityIdentifier("document-page-scroll")
                #if os(iOS)
                // Alongside the page's own gestures (as a gesture of its own
                // it never saw the drag), standing aside for any drag that
                // moved something on the page (`PageGestures`). Off while
                // zoomed in, so the drag pans as before; not there at all in
                // a notebook, whose scrolling is its own.
                .modifier(SwipeAttachment(gesture: swipeToTurn, attached: turnPage != nil && !isContinuous,
                                          active: swipeTurnsPages))
                #endif
                #if os(macOS)
                // The owner asked for the bar along the bottom gone and the
                // one down the right kept. Hiding the indicator for one axis
                // is presentation only: the page still pans horizontally by
                // trackpad, scroll wheel and drag, and the vertical indicator
                // keeps its normal behaviour. iOS already shows these only
                // while scrolling, so it is left alone.
                .scrollIndicators(.hidden, axes: .horizontal)
                #endif
                .onPreferenceChange(NotebookPageFrames.self) { frames in
                    selectVisiblePage(frames, viewport: proxy.frame(in: .global))
                }
                .onChange(of: model.selectedPageID) { _, id in
                    guard let id else { return }
                    if scrollSelection == id { scrollSelection = nil; return }
                    if isContinuous {
                        jumpTarget = id
                        reader.scrollTo(id, anchor: .center)
                    } else { zoom = 1 }
                }
                .task(id: model.pages.map(\.id)) {
                    // A new page must enter the lazy stack before a jump can
                    // resolve its anchor. Keep the visible-page tracker parked
                    // while this explicit navigation completes.
                    guard isContinuous, let id = model.selectedPageID else { return }
                    jumpTarget = id
                    await Task.yield()
                    reader.scrollTo(id, anchor: .center)
                    hasPositionedInitialPage = true
                }
                .background(isNight ? NightMode.canvas : Theme.canvas)
                .onChange(of: recenterRequest) { _, _ in
                    guard let id = model.selectedPageID else { return }
                    reader.scrollTo(id, anchor: .center)
                }
                .onChange(of: find?.shownFocus) { _, _ in
                    // The current hit is drawn; bring it into view.
                    withAnimation { reader.scrollTo(DocumentFind.anchorID, anchor: .center) }
                }
                .onChange(of: readAloud?.shownLine) { _, _ in
                    // The line being read moved: scroll only as far as it
                    // takes to keep it on screen, so a page that fits stays put.
                    withAnimation { reader.scrollTo(ReadAloud.anchorID) }
                }
                .onChange(of: fitWidthRequest) { _, _ in
                    // Fit is the whole page in the window. This is the page
                    // as wide as the window, however tall that leaves it.
                    guard let page = model.selectedPage else { return }
                    let fitted = fittedSize(page.geometry.pageSize, in: proxy.size)
                    let inset: CGFloat = showsZoomButtons ? 32 : 12
                    zoom = PageZoom.clamp(max(proxy.size.width - inset * 2, 50) / max(fitted.width, 1))
                }
                .onChange(of: proxy.size) { _, _ in
                    if textSession.isEditing {
                        withAnimation { reader.scrollTo("inline-text-anchor", anchor: .center) }
                    }
                }
                #if os(macOS)
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let base = pinchBase ?? zoom
                            pinchBase = base
                            zoom = min(max(base * value.magnification, Self.zoomSteps.first!), Self.zoomSteps.last!)
                        }
                        .onEnded { _ in pinchBase = nil }
                )
                #endif
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            #if os(iOS)
            if showsZoomWindow, let page = model.selectedPage { zoomWindowPanel(on: page) }
            #endif
            // Hidden while marking up: the tool palette covers this spot
            // (pinch still zooms).
            if showsZoomButtons, !isMarkingUp, !usesStudioTools {
                HStack(spacing: 18) {
                    Button { step(-1) } label: { Label(L10n.zoomOut, systemImage: "minus.magnifyingglass") }
                        .keyboardShortcut("-", modifiers: .command)
                        .disabled(zoom <= Self.zoomSteps.first!)
                    Button { zoom = 1 } label: { Label(L10n.zoomToFit, systemImage: "arrow.up.left.and.down.right.magnifyingglass") }
                        .keyboardShortcut("0", modifiers: .command)
                    Button { step(1) } label: { Label(L10n.zoomIn, systemImage: "plus.magnifyingglass") }
                        .keyboardShortcut("+", modifiers: .command)
                        .disabled(zoom >= Self.zoomSteps.last!)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(Theme.canvas)
            }
        }

    }

    #if os(iOS)
    private func zoomWindowPanel(on page: Page) -> some View {
        ZoomWindowPanel(model: model, page: page, state: zoomWindow, objects: canvasObjects(on: page),
                        zKeyFloor: model.selectedPageObjects.filter { $0.pageID == page.id }.map(\.zKey).max(),
                        drawsProtectedInk: pageDrawsProtectedInk(on: page), fingerDrawing: fingerDrawing,
                        tool: inkTool, color: tools.color(for: inkTool), width: tools.width(for: inkTool),
                        eraserMode: tools.eraserMode, style: tools.drawingStyle(for: inkTool),
                        undoManager: undoManager, close: { zoomWindowShown.wrappedValue = false })
    }
    #endif

    private func selectVisiblePage(_ frames: [PageID: CGRect], viewport: CGRect) {
        // The window changed width: Document Utilities opened or closed, the
        // device turned, the window was resized. Every page refits, so the
        // same scroll offset now shows a different page — and "most visible"
        // would quietly change the current page to a neighbour. Nobody
        // scrolled; hold the current page and bring it back to centre.
        if abs(viewport.width - lastViewportWidth) > 0.5 {
            let hadWidth = lastViewportWidth > 0
            lastViewportWidth = viewport.width
            if hadWidth, isContinuous, hasPositionedInitialPage, let id = model.selectedPageID {
                jumpTarget = id
                recenterRequest &+= 1
            }
            return
        }
        guard isContinuous, hasPositionedInitialPage, !textSession.isSelected, !isSelectingVisiblePage,
              !model.isChangingNotebookPage else { return }
        // Prefer the page with the greatest visible paper area. When two
        // sheets fit completely, keep the earlier one instead of skipping it.
        let visible = model.pages.compactMap { page -> (PageID, CGFloat)? in
            guard let frame = frames[page.id], frame.intersects(viewport) else { return nil }
            return (page.id, frame.intersection(viewport).height)
        }
        let closest = visible.max(by: { $0.1 < $1.1 }).flatMap { best in visible.first { $0.1 >= best.1 - 1 }?.0 }
        if let target = jumpTarget {
            // Held until the jump has landed: the page across the middle of
            // the view, or the one most on screen. Merely on screen is not
            // enough. After a refit the page is often already showing a strip
            // at an edge; letting go there let the next pass, made before the
            // recentring scroll, choose the page beside it, and closing
            // Document Tools on page 3 left the reader on page 2 (2026-11-20).
            guard let frame = frames[target], frame.minY <= viewport.midY && frame.maxY >= viewport.midY
                    || closest == target else { return }
            jumpTarget = nil
            return
        }
        guard let closest, closest != model.selectedPageID else { return }
        activate(closest, fromScroll: true)
    }

    private func activate(_ id: PageID, fromScroll: Bool) {
        guard !isSelectingVisiblePage else { return }
        isSelectingVisiblePage = true
        Task {
            defer { isSelectingVisiblePage = false }
            guard await textSession.finish(undoManager: undoManager),
                  model.pages.contains(where: { $0.id == id }) else { return }
            if fromScroll { scrollSelection = id }
            model.selectedPageID = id
        }
    }

    /// Two-page view applies: asked for, a document, and a spread to show.
    private var usesSpreads: Bool { twoPages && !isContinuous && model.selectedPage != nil }

    #if os(iOS)
    /// A quick flick across a document's page turns it, as the stepper's
    /// arrows do (owner, 2026-12-03, the GoodNotes quick wins). Only while the
    /// page fits (zoomed in, a drag pans) and nothing is being drawn, typed,
    /// measured, filled in or selected. Not on the Mac, where a drag on the
    /// page selects its words.
    private var swipeTurnsPages: Bool {
        turnPage != nil && !isContinuous && zoom <= 1.01 && !isMarkingUp
    }

    private var swipeToTurn: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard let turnPage, !isContinuous, zoom <= 1.01, !isMarkingUp, !textSession.isSelected,
                      !measuring.wrappedValue, !fillingFields.wrappedValue,
                      textSelection?.hasSelection != true, textSelection?.isDragging != true,
                      !PageGestures.movedRecently() else { return }
                let across = value.predictedEndTranslation.width, down = value.predictedEndTranslation.height
                guard abs(across) > 120, abs(across) > abs(down) * 2 else { return }
                turnPage(across < 0 ? 1 : -1)
            }
    }
    #endif

    /// The spread holding the page being read: its pages side by side, each
    /// fitted to its share of the width. Each is an ordinary page surface —
    /// its own find hits, bookmark ribbon and night filter — and only the
    /// page being read carries the ink canvas and selection; touching the
    /// other makes it the page being read, as tapping a preview always has.
    private func spreadSurface(in proxy: GeometryProxy) -> some View {
        let spread = TwoPageView.spread(for: model.selectedPage, in: model.pages, coverAlone: coverAlone)
        let room = TwoPageView.room(for: spread.count, in: proxy.size)
        return HStack(alignment: .center, spacing: TwoPageView.gap) {
            ForEach(spread) { page in
                pageSurface(page, in: proxy, room: room)
                    .background {
                        GeometryReader { paper in
                            Color.clear.preference(key: NotebookPageFrames.self,
                                value: [page.id: paper.frame(in: .global)])
                        }
                    }
                    .id(page.id)
            }
        }
        .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("document-spread")
        .accessibilityValue(spread.compactMap { page in
            model.pages.firstIndex { $0.id == page.id }.map { String($0 + 1) }
        }.joined(separator: "-"))
    }

    private func pageSurface(_ page: Page, in proxy: GeometryProxy, room: CGSize? = nil) -> some View {
        let active = page.id == model.selectedPageID
        let index = model.pages.firstIndex(where: { $0.id == page.id }) ?? 0
        let fitted = fittedSize(page.geometry.pageSize, in: room ?? proxy.size)
        let held = textSession.page?.id == page.id ? textSession.canvasSize : nil
        let size = held.map { CGSize(width: $0.width * zoom / textSession.canvasZoom,
                                     height: $0.height * zoom / textSession.canvasZoom) }
            ?? CGSize(width: fitted.width * zoom, height: fitted.height * zoom)
        let base = PageImageView(page: page, pixelSize: max(size.width, size.height) * displayScale,
                      accessibilityLabel: L10n.pageLabel(index + 1, of: model.pages.count),
                      // While a recording plays with the notes, its replay draws the ink.
                      includesInk: (!active || pageShowsInk || pageDrawsProtectedInk(on: page))
                          && !(active && model.audio.isReplaying),
                      excludingObjectIDs: (textSession.page?.id == page.id ? textSession.excludedIDs : [])
                          .union(active ? lassoHiddenIDs : [])
                          .union(revealedTape)
                          .union(active && pageDrawsProtectedInk(on: page) ? Set(canvasObjects(on: page).map(\.id)) : []),
                      isNight: isNight)
            .accessibilityIdentifier(active ? "document-page-image" : "notebook-preview-\(page.id)")
            .accessibilityValue(active ? L10n.strokeCount(model.selectedPageObjects.filter {
                guard $0.pageID == page.id else { return false }
                if case .ink = $0.payload { return true }
                return false
            }.count) : "")
            .frame(width: size.width, height: size.height)
        // Three runs of layers, each added by a function of its own and called
        // one inside the other, so no one function holds the whole chain on
        // a device's 1 MB main-thread stack (CLAUDE.md).
        return pageSurfaceTop(pageMarkingLayers(pageReadingLayers(base, page: page, active: active, size: size, in: proxy),
                                                page: page, active: active, size: size, in: proxy),
                              page: page, index: index, active: active, size: size)
    }

    /// What lies over the page while it is read: find's and Read Aloud's
    /// highlights, the page's own words and links, and the marks that can be
    /// picked up and moved.
    @inline(never)
    private func pageReadingLayers<Content: View>(_ content: Content, page: Page, active: Bool, size: CGSize,
                                                  in proxy: GeometryProxy) -> some View {
        content
            // What find found on this page. It takes no touches.
            .overlay {
                if let find, find.isPresented {
                    let pageSize = page.geometry.pageSize
                    FindHighlightsOverlay(find: find, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)))
                }
            }
            // The word being read aloud. It takes no touches.
            .overlay {
                if readAloud?.pageID == page.id {
                    let pageSize = page.geometry.pageSize
                    ReadAloudHighlight(page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)))
                }
            }
            // Selecting the page's own words. Only while reading: a drawing
            // tool owns the page, and so does a text box being typed in or
            // placed. Beneath the layers that move marks, so those keep
            // their touches.
            .overlay {
                if active, !isMarkingUp, !textSession.isSelected, !textSession.isPlacing, let textSelection {
                    let pageSize = page.geometry.pageSize
                    let mapping = page.geometry.sourceToPage.concatenating(
                        CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height))
                    TextSelectionOverlay(selection: textSelection, model: model, page: page,
                        sourceToView: mapping,
                        undoManager: undoManager, claimsCopyShortcut: find?.isTyping != true,
                        onEditText: model.isReadOnly ? nil : { (object: PageObject) in
                            // The new words open at once to be retyped, over the
                            // patches that hide the old ones.
                            guard let current = model.pages.first(where: { $0.id == object.pageID }) else { return }
                            textSession.select(object, on: current, sourceToView: mapping, zoom: zoom)
                            textSession.selectsAllOnNextFocus = true
                            textSession.edit()
                        },
                        // A lifted picture is selected at once, to be dragged and resized.
                        onEditPicture: model.isReadOnly ? nil : { (object: PageObject) in selectedMark = object.id },
                        readOnly: model.isReadOnly)
                }
            }
            // The page's own links. Over the text selection, so a tap on a
            // link follows it; under the marks, which keep their touches.
            .overlay {
                if active, !isMarkingUp, !textSession.isSelected, !textSession.isPlacing {
                    let pageSize = page.geometry.pageSize
                    PageLinksOverlay(model: model, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                        showPage: { activate($0, fromScroll: false) })
                }
            }
            // Text boxes and placed images can be picked up and
            // moved. Stood down while the ink canvas is up, which
            // owns the whole page then.
            .overlay {
                if active && !isMarkingUp {
                    let pageSize = page.geometry.pageSize
                    if !model.isReadOnly {
                    MovableMarksOverlay(
                        model: model, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width,
                                              y: size.height / pageSize.height)),
                        undoManager: undoManager, includesText: false,
                        selected: $selectedMark)
                    }
                    TapeRevealOverlay(model: model, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                        revealed: $revealedTape)
                    if !model.isReadOnly {
                    InlineTextOverlay(session: textSession, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                        // GeometryReader already occupies the safe content area.
                        // Convert its actual viewport into the scrolled page's space;
                        // safeAreaInsets include ancestors and must not be subtracted again.
                        visible: proxy.frame(in: .global)
                            .offsetBy(dx: -pageFrame.minX, dy: -pageFrame.minY)
                            .intersection(CGRect(origin: .zero, size: size)),
                        zoom: zoom, undoManager: undoManager)
                    if fillingFields.wrappedValue {
                        FieldFillOverlay(model: model, page: page,
                            sourceToView: page.geometry.sourceToPage.concatenating(
                                CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                            visible: proxy.frame(in: .global)
                                .offsetBy(dx: -pageFrame.minX, dy: -pageFrame.minY)
                                .intersection(CGRect(origin: .zero, size: size)),
                            session: textSession, zoom: zoom, undoManager: undoManager) { fillingFields.wrappedValue = false }
                    }
                    }
                }
            }
    }

    /// The tool in hand: the lasso, a shape, or the ink canvas.
    @inline(never)
    private func pageMarkingLayers<Content: View>(_ content: Content, page: Page, active: Bool, size: CGSize,
                                                  in proxy: GeometryProxy) -> some View {
        content
            .overlay {
                if active && isMarkingUp && inkTool == .lasso {
                    let pageSize = page.geometry.pageSize
                    let mapping = page.geometry.sourceToPage.concatenating(
                        CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height))
                    PageSelectionOverlay(model: model, page: page, sourceToView: mapping,
                        visible: proxy.frame(in: .global).offsetBy(dx: -pageFrame.minX, dy: -pageFrame.minY)
                            .intersection(CGRect(origin: .zero, size: size)),
                        mode: tools.lassoMode, selectAllRequest: selectAllRequest, enablesTwoFingerNavigation: isContinuous,
                        allowed: tools.lassoContent, undoManager: undoManager,
                        hiddenIDs: $lassoHiddenIDs, selectedIDsChanged: { lassoSelectedIDs = $0 }) { object in
                            onLeaveSelection()
                            switch object.payload {
                            case .text: textSession.select(object, on: page, sourceToView: mapping, zoom: zoom); textSession.edit()
                            case .image: selectedMark = object.id
                            default: break
                            }
                        }
                }
            }
            .overlay {
                if active && isMarkingUp && inkTool == .shape {
                    let pageSize = page.geometry.pageSize
                    ShapeDrawOverlay(
                        model: model, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                        kind: tools.shapeKind, color: tools.shapeColor, width: tools.shapeWidth,
                        fill: tools.shapeFillColor, locksAspect: tools.shapeLocksAspect, undoManager: undoManager)
                }
                if active && model.audio.isReplaying {
                    RecordingReplayOverlay(audio: model.audio, page: page,
                                           objects: model.selectedPageObjects.filter { $0.pageID == page.id }, size: size)
                }
                if active && measuring.wrappedValue {
                    let pageSize = page.geometry.pageSize
                    MeasureOverlay(
                        model: model, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                        visible: proxy.frame(in: .global).offsetBy(dx: -pageFrame.minX, dy: -pageFrame.minY)
                            .intersection(CGRect(origin: .zero, size: size)),
                        undoManager: undoManager) { measuring.wrappedValue = false }
                }
            }
            #if os(macOS)
            .overlay {
                if active && isMarkingUp && inkTool != .lasso && inkTool != .shape && !model.audio.isReplaying {
                    let pageSize = page.geometry.pageSize
                    MacInkCanvas(
                        model: model, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width,
                                              y: size.height / pageSize.height)),
                        tool: inkTool, color: tools.color(for: inkTool), width: tools.width(for: inkTool),
                        eraserMode: tools.eraserMode, style: tools.drawingStyle(for: inkTool),
                        undoManager: undoManager)
                }
            }
            #endif
            #if os(iOS)
            .overlay {
                if active && isMarkingUp && inkTool != .lasso && inkTool != .shape && !model.audio.isReplaying {
                    let pageSize = page.geometry.pageSize
                    // Only this page's objects: right after a page switch the
                    // previous page's are still loaded.
                    InkCanvas(pageID: page.id, objects: canvasObjects(on: page),
                              sourceToView: page.geometry.sourceToPage.concatenating(
                                  CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                              fingerDrawing: fingerDrawing, documentUndoManager: undoManager,
                              studioTool: usesStudioTools ? inkTool : nil, enablesTwoFingerNavigation: isContinuous,
                              studioColor: tools.color(for: inkTool), studioWidth: tools.width(for: inkTool),
                              eraserMode: tools.eraserMode, style: tools.drawingStyle(for: inkTool),
                              zKeyFloor: model.selectedPageObjects.filter { $0.pageID == page.id }.map(\.zKey).max()) { saving, deleting in
                        Task { await model.changeInk(on: page.id, saving: saving, deleting: deleting, undoManager: undoManager) }
                    }
                }
            }
            #endif
    }

    /// What lies over everything else on the page: links on marks, the tap
    /// that makes another page the current one, the bookmark ribbon, and
    /// night mode.
    @inline(never)
    private func pageSurfaceTop<Content: View>(_ content: Content, page: Page, index: Int, active: Bool,
                                               size: CGSize) -> some View {
        content
            // Links on marks, over every tool, so a tap on a badge follows
            // its link whatever is in hand.
            .overlay {
                if active {
                    let pageSize = page.geometry.pageSize
                    // Notes placed at a spot, and the tap that places one.
                    PlacedNotesOverlay(model: model, page: page,
                        pageToView: CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height),
                        undoManager: undoManager, readOnly: model.isReadOnly)
                    MarkLinkBadges(model: model, page: page,
                        sourceToView: page.geometry.sourceToPage.concatenating(
                            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height)),
                        hiddenIDs: lassoHiddenIDs
                            .union(isMarkingUp && inkTool == .lasso ? lassoSelectedIDs : [])
                            .union(textSession.page?.id == page.id ? textSession.excludedIDs : []),
                        showPage: { activate($0, fromScroll: false) })
                    #if os(iOS)
                    if showsZoomWindow, zoomWindow.pageID == page.id {
                        ZoomWindowFrame(state: zoomWindow, page: page, viewSize: size)
                    }
                    #endif
                }
            }
            .onGeometryChange(for: CGRect.self) { pageProxy in
                pageProxy.frame(in: .global)
            } action: { if active { pageFrame = $0 } }

            .overlay {
                if !active {
                    Button { activate(page.id, fromScroll: true) } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.pageLabel(index + 1, of: model.pages.count))
                }
            }
            // The reader's mark on a bookmarked page. It takes no touches.
            .overlay(alignment: .topTrailing) { PageBookmarkRibbon(pageID: page.id) }
            // Night mode turns the page and everything drawn on it, live
            // ink and typing included. Last, so nothing is left out.
            .nightFilter(isNight)
    }

    private func fittedSize(_ page: CGSize, in container: CGSize) -> CGSize {
        let inset: CGFloat = showsZoomButtons ? 32 : 12
        let available = CGSize(width: max(container.width - inset * 2, 50), height: max(container.height - inset * 2, 50))
        // Compact editors scroll vertically instead of shrinking the paper
        // and its contextual controls to the height left by large navigation.
        let scale = showsZoomButtons
            ? min(available.width / page.width, available.height / page.height)
            : available.width / page.width
        return CGSize(width: page.width * scale, height: page.height * scale)
    }

    private func step(_ direction: Int) {
        zoom = PageZoom.step(zoom, direction: direction)
    }
}

/// Brightness and contrast, committed when a slider is released so each
/// adjustment is one undoable, durably saved edit.
private struct AdjustmentsPanel: View {
    let model: DocumentModel
    let undoManager: UndoManager?
    @State private var brightness: Double = 0
    @State private var contrast: Double = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PanelSection(title: L10n.brightness) {
                    Slider(value: $brightness, in: -0.5...0.5) { editing in
                        if !editing { commit() }
                    } label: {
                        Text(L10n.brightness)
                    }
                }
                PanelSection(title: L10n.contrast) {
                    Slider(value: $contrast, in: 0.5...2) { editing in
                        if !editing { commit() }
                    } label: {
                        Text(L10n.contrast)
                    }
                }
                Button(L10n.resetAdjustments) {
                    brightness = 0
                    contrast = 1
                    commit()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
        }
        .frame(minWidth: 300)
        .toolPanelAppearance()
        .onAppear {
            brightness = model.selectedPage?.transform.brightness ?? 0
            contrast = model.selectedPage?.transform.contrast ?? 1
        }
    }

    private func commit() {
        Task { await model.setAdjustments(brightness: brightness, contrast: contrast, undoManager: undoManager) }
    }
}

extension PageFilter {
    var title: String {
        switch self {
        case .original: L10n.filterOriginal
        case .grayscale: L10n.filterGrayscale
        case .blackAndWhite: L10n.filterBlackAndWhite
        }
    }
}

#if os(iOS)
/// The page-turning flick, on a document only: a notebook's scroll view gets
/// no gesture of it at all, even an inactive one.
private struct SwipeAttachment<G: Gesture>: ViewModifier {
    let gesture: G
    let attached: Bool
    let active: Bool

    func body(content: Content) -> some View {
        if attached {
            content.simultaneousGesture(gesture, including: active ? .all : .subviews)
        } else {
            content
        }
    }
}
#endif

/// Hide Toolbars (owner, 2026-12-03, the GoodNotes quick wins): the
/// navigation bar (the window's toolbar on the Mac) and the app's sidebar
/// give the page the screen; the tab strip, the tools and the bottom bar go
/// with them (`DocumentView.bars`), and find closes. Read Aloud's bar stays
/// while it reads, to stop it. The status bar stays: inside the navigation
/// stack `statusBarHidden` is not honoured (seen on iPhone 17 Pro). One
/// button in the corner, or Escape, brings them all back. A modifier of its
/// own, so the editor's chains stay short.
private struct ChromeHiding: ViewModifier {
    @Binding var isHiding: Bool
    @Environment(\.hideAppSidebar) private var hideAppSidebar
    @Environment(\.pageNightMode) private var isNight

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .toolbar(isHiding ? .hidden : .automatic, for: .navigationBar)
            #else
            .toolbar(isHiding ? .hidden : .automatic, for: .windowToolbar)
            #endif
            // The strip the bar leaves takes the page's background.
            .background { if isHiding { (isNight ? NightMode.canvas : Theme.canvas).ignoresSafeArea() } }
            .onChange(of: isHiding) { _, hiding in hideAppSidebar?(hiding) }
            .onDisappear { if isHiding { hideAppSidebar?(false) } }
    }
}

/// Hides the app's sidebar while a document's toolbars are hidden, and gives
/// it back after (`ChromeHiding`).
struct HideAppSidebarAction: Sendable {
    let handler: @MainActor @Sendable (Bool) -> Void

    @MainActor func callAsFunction(_ hide: Bool) { handler(hide) }
}

extension EnvironmentValues {
    /// Set by `RootView` around its split view; nil where there is no sidebar.
    @Entry var hideAppSidebar: HideAppSidebarAction?
}

/// Read Only (owner, 2026-12-03, the GoodNotes quick wins): as it comes on,
/// every tool is put down, the Pencil's palette and a tool's settings close,
/// and Document Tools closes; while it is on, a tool picked up some other
/// way (the zoom window) is put down again at once. Document Tools can be
/// opened again, with the reading tools only (`readingSections`; owner:
/// "Yes, lock everything except reading"). A modifier of its own, so the
/// editor's chains stay short.
private struct ReadOnlyClamp: ViewModifier {
    let isReadOnly: Bool
    let textSession: InlineTextSession
    @Binding var isMarkingUp: Bool
    @Binding var isMeasuring: Bool
    @Binding var isFillingFields: Bool
    @Binding var isShowingPDFTools: Bool
    @Binding var isShowingZoomWindow: Bool
    let putDownOthers: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: isReadOnly, initial: true) { _, on in if on { putDown() } }
            .onChange(of: isMarkingUp) { _, on in if on && isReadOnly { isMarkingUp = false } }
            .onChange(of: isMeasuring) { _, on in if on && isReadOnly { isMeasuring = false } }
            .onChange(of: isFillingFields) { _, on in if on && isReadOnly { isFillingFields = false } }
            .onChange(of: isShowingZoomWindow) { _, on in if on && isReadOnly { isShowingZoomWindow = false } }
            .onChange(of: textSession.isPlacing) { _, on in if on && isReadOnly { textSession.isPlacing = false } }
    }

    private func putDown() {
        isMarkingUp = false
        isMeasuring = false
        isFillingFields = false
        isShowingPDFTools = false
        isShowingZoomWindow = false
        textSession.isPlacing = false
        textSession.placesCallout = false
        putDownOthers()
    }
}
