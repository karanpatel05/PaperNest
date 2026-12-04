import Foundation
import ImageIO
import Observation
import PaperTackCore
import PaperTackImport
import PaperTackRender
import PaperTackStore

/// State and edits for one open document. Every edit commits to the store
/// first; `pages` reflects only committed state, and each edit registers its
/// inverse with the window's undo manager.
@MainActor @Observable
final class DocumentModel {
    let itemID: ItemID
    let session: LibrarySession
    private(set) var item: LibraryItem?
    private(set) var pages: [Page] = []
    /// What the authors of this document's PDFs allow. Read from the stored
    /// originals whenever the pages are; never saved.
    private(set) var permissions = DocumentPermissions.unrestricted
    private(set) var hasLoaded = false
    /// Read Only (the GoodNotes quick wins): the editor offers reading only:
    /// no tool, no mark moved or typed in, no page changed, no undo. Words
    /// can still be selected and copied, links followed, pages turned and
    /// bookmarked. Since 2026-12-03 (owner: "Yes, lock everything except
    /// reading") the model refuses every edit of the document itself while
    /// it is on (`store`), not only the screen. Remembered per document on
    /// this device (schema v31, `LibraryStore.isReadOnly`): read on the
    /// first load, so a document left read only opens read only; changed
    /// through `setReadOnly(_:undoManager:)`.
    private(set) var isReadOnly = false
    /// The last Read Only write, which the next one waits for, so the
    /// library and the window end on the last choice made.
    private var readOnlyWrite: Task<Void, Never>?
    var selectedPageID: PageID? {
        didSet { if selectedPageID != oldValue { keepReadingPosition() } }
    }
    /// The pending write of where the document was left.
    private var readingPositionTask: Task<Void, Never>?
    var presentedError: PresentedError?
    /// A note waiting for a tap on its page, which says where it goes. Set by
    /// Place on Page and Move; nil once placed or cancelled.
    var notePlacement: NotePlacement?
    /// A Pro feature that was just refused. The document screen shows the paywall for it.
    var proPaywall: ProFeature?
    /// Pages saved to start other pages from, by name, for the Insert tool.
    private(set) var savedTemplates: [SavedPageTemplate] = []
    private(set) var isChangingNotebookPage = false
    private var historyTask: Task<Void, Never>?
    private var pendingHistory = 0
    private var historyGeneration = 0
    /// Pages finished, pages in total, while text recognition runs.
    private(set) var recognitionProgress: (done: Int, total: Int)?

    /// Audio recorded in this document, and playing it.
    let audio: DocumentAudio

    init(itemID: ItemID, session: LibrarySession) {
        self.itemID = itemID
        self.session = session
        audio = DocumentAudio(itemID: itemID, session: session)
    }

    /// The library, for what reads this document and for what is the
    /// library's own (Favorite, stickers, page templates): never refused.
    private var libraryStore: LibraryStore? { session.environment?.store }
    /// The library, for what writes this document: nil while it is read only
    /// (owner, 2026-12-03: "Yes, lock everything except reading"). Every
    /// edit, and every undo or redo of one, reaches the library through
    /// here, so one that was already on its way when Read Only came on (a
    /// photo still loading, scanned pages being prepared) stops instead of
    /// landing.
    private var store: LibraryStore? { isReadOnly ? nil : libraryStore }

    var isRecognizing: Bool { recognitionProgress != nil }

    /// Reads the printed text on every page and saves it, which is what makes
    /// a scan findable. Each page is saved as it finishes, so a long document
    /// is useful before the last page is done, and a failure on one page does
    /// not discard the others.
    func recognizeText(on pageID: PageID? = nil) async {
        let ids = Set(pages.filter { pageID == nil || $0.id == pageID }.map(\.id))
        _ = await recognizeText(pageIDs: ids, languages: RecognitionLanguagePreference.choice().using)
    }

    /// Explicit panel choices use the same durable per-page recognition path.
    /// Returns only the number of completed results actually committed.
    func recognizeText(pageIDs: Set<PageID>, languages requested: [String], reportsErrors: Bool = true) async -> Int {
        guard SubscriptionStore.shared.allows(.textRecognition) else {
            proPaywall = .textRecognition
            return 0
        }
        await finishPendingHistory()
        guard let store, let renderer = session.environment?.renderer, recognitionProgress == nil else { return 0 }
        let languages = TextRecognizer.supportedLanguages(from: requested)
        let pages = self.pages.filter { pageIDs.contains($0.id) }
        guard !pages.isEmpty, !languages.isEmpty else { return 0 }
        let recognizer = TextRecognizer(languages: languages)
        var completed = 0
        recognitionProgress = (0, pages.count)
        defer { recognitionProgress = nil }
        for (index, page) in pages.enumerated() {
            // Read Only came on while it ran: the pages read so far are kept,
            // the rest are not read.
            guard !isReadOnly else { break }
            do {
                var result = PageRecognition(pageID: page.id, sourceRevision: page.revision,
                                             engineVersion: TextRecognizer.engineVersion, status: .failed,
                                             languages: languages, lines: [])
                if let image = try await renderer.renderSourceForRecognition(page, pixelsPerPoint: 2) {
                    // Someone asked and is waiting: ahead of the background pass.
                    result.lines = try await recognizer.recognizeOnADedicatedThread(image, priority: .someoneIsWaiting)
                    result.status = .completed
                }
                try await store.saveRecognition(result)
                if result.status == .completed { completed += 1 }
            } catch {
                if reportsErrors { presentedError = .saveFailed() }
            }
            recognitionProgress = (index + 1, pages.count)
        }
        session.didChange()
        return completed
    }

    var selectedPage: Page? { pages.first { $0.id == selectedPageID } }
    var selectedIndex: Int? { pages.firstIndex { $0.id == selectedPageID } }

    func load() async {
        guard let store = libraryStore else { return }
        do {
            item = try await store.item(itemID)
            pages = try await store.pages(of: itemID)
            if !hasLoaded, readOnlyWrite == nil {
                // Left read only, opened read only (device state, not synced).
                isReadOnly = (try? await store.isReadOnly(itemID)) ?? false
            }
            if !hasLoaded, selectedPageID == nil,
               let left = try? await store.readingPosition(of: itemID), pages.contains(where: { $0.id == left }) {
                // Opened again where it was left; a search hit's page, below, still wins.
                selectedPageID = left
            }
            if selectedPageID == nil || !pages.contains(where: { $0.id == selectedPageID }) {
                selectedPageID = pages.first?.id
            }
            // Read again with the pages: a merge can bring in a page whose
            // author allows less. Unreadable means nothing is allowed.
            let limits = (try? await session.environment?.renderer.permissions(for: pages)) ?? .unknown
            if limits != permissions { permissions = limits }
            hasLoaded = true
            applyPageRequest()
            // Saved on another document's screen, they are offered here too.
            savedTemplates = (try? await store.savedTemplates()) ?? savedTemplates
        } catch {
            presentedError = .saveFailed()
        }
    }

    /// Remembers the page shown, a moment after it stops changing, so a fast
    /// scroll through a long document writes once. Only after the first load:
    /// choosing the page to open at is not reading it. The write does not
    /// hold the model, and finishes after the document closes.
    private func keepReadingPosition() {
        guard hasLoaded, let pageID = selectedPageID, let store = libraryStore else { return }
        readingPositionTask?.cancel()
        let itemID = itemID
        readingPositionTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            try? await store.setReadingPosition(pageID, of: itemID)
        }
    }

    /// Read Only on or off: remembered for the next opening first, then the
    /// window changes. Device state, like where the document was left: not
    /// an edit (its dates do not move) and not synced, so sync is not told;
    /// the screens reload (`LibrarySession.deviceStateDidChange`), so the
    /// library's Rename follows it. A choice that cannot be remembered (the document gone from the
    /// library meanwhile) still changes this window.
    ///
    /// Turning it on also clears this document's undo history in
    /// `undoManager`: the Mac's Edit menu and the iPad's three-finger swipe
    /// reach undo without the editor's buttons, and an undo is an edit. Its
    /// steps are this model's alone (every one is registered with it as the
    /// target), so another document's history in the same window stays.
    func setReadOnly(_ on: Bool, undoManager: UndoManager? = nil) async {
        let previous = readOnlyWrite
        let write = Task { [store = libraryStore, itemID] in
            await previous?.value
            try? await store?.setReadOnly(on, for: itemID)
        }
        readOnlyWrite = write
        await write.value
        isReadOnly = on
        // The library shows it too (no Rename for a read-only document).
        session.deviceStateDidChange()
        if on {
            undoManager?.removeAllActions(withTarget: self)
            historyDidChange()
        }
    }

    /// Shows the page a search hit asked for, if it is in this document.
    /// Waits for the first load, so a request made while the document opens
    /// is not taken before there are pages to show it on.
    func applyPageRequest() {
        guard hasLoaded, let id = session.takePageRequest(for: itemID),
              pages.contains(where: { $0.id == id }) else { return }
        selectedPageID = id
    }

    // MARK: - The document itself (title menu)

    func rename(to name: String) async {
        guard let store else { return }
        do {
            item = try await store.rename(itemID, to: name)
            session.didChange()
        } catch {
            presentedError = .saveFailed()
        }
    }

    func setFavorite(_ isFavorite: Bool) async {
        guard let store = libraryStore else { return }
        do {
            try await store.setFavorite(itemID, isFavorite)
            item = try await store.item(itemID)
            session.didChange()
        } catch {
            presentedError = .saveFailed()
        }
    }

    // MARK: - Transform edits

    func rotate(clockwise: Bool, undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let page = selectedPage else { return }
        var t = page.transform
        t.rotation = clockwise ? t.rotation.rotatedClockwise() : t.rotation.rotatedCounterclockwise()
        await apply(t, to: page.id, actionName: L10n.undoRotate, undoManager: undoManager)
    }

    // MARK: Speaker notes

    /// The document's speaker notes, by page, for a presentation.
    func speakerNotes() async -> [PageID: String] {
        guard let store = libraryStore else { return [:] }
        return (try? await store.speakerNotes(of: itemID)) ?? [:]
    }

    /// A page's speaker note; empty when it has none.
    func speakerNote(on pageID: PageID) async -> String {
        guard let store = libraryStore else { return "" }
        return (try? await store.speakerNote(on: pageID)) ?? ""
    }

    /// Sets a page's speaker note, committed before it returns; one undo
    /// step puts the old note back. Blank text removes the note.
    func setSpeakerNote(_ text: String, on pageID: PageID, undoManager: UndoManager?) async {
        await finishPendingHistory()
        let old = await speakerNote(on: pageID)
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard old != text, !(blank && old.isEmpty), await commitSpeakerNote(text, on: pageID) else { return }
        registerSpeakerNoteUndo(restoring: old, redoing: text, pageID: pageID, undoManager: undoManager)
    }

    private func registerSpeakerNoteUndo(restoring old: String, redoing new: String, pageID: PageID, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerSpeakerNoteUndo(restoring: new, redoing: old, pageID: pageID, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) { await model.commitSpeakerNote(old, on: pageID) }
            }
        }
        undoManager?.setActionName(L10n.speakerNotes)
        historyDidChange()
    }

    @discardableResult
    private func commitSpeakerNote(_ text: String, on pageID: PageID) async -> Bool {
        guard let store else { return false }
        do {
            try await store.setSpeakerNote(text, on: pageID)
            return true
        } catch {
            presentedError = .saveFailed()
            return false
        }
    }

    func setFilter(_ filter: PageFilter, undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let page = selectedPage, page.transform.filter != filter else { return }
        var t = page.transform
        t.filter = filter
        await apply(t, to: page.id, actionName: L10n.undoFilter, undoManager: undoManager)
    }

    func setAdjustments(brightness: Double, contrast: Double, undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let page = selectedPage else { return }
        var t = page.transform
        t = PageTransform(crop: t.crop, rotation: t.rotation, filter: t.filter, brightness: brightness, contrast: contrast)
        await apply(t, to: page.id, actionName: L10n.undoAdjust, undoManager: undoManager)
    }

    /// Applies a crop drawn in the crop editor. A crop that only differs by
    /// rounding from the current one is not recorded as an edit.
    func setCrop(_ crop: NormalizedRect, undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let page = selectedPage, !page.transform.crop.isApproximately(crop) else { return }
        var t = page.transform
        t.crop = crop.isApproximately(.full) ? .full : crop
        await apply(t, to: page.id, actionName: L10n.undoCrop, undoManager: undoManager)
    }

    func revertToOriginal(undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let page = selectedPage else { return }
        await apply(.identity, to: page.id, actionName: L10n.revertToOriginal, undoManager: undoManager)
    }

    private func apply(_ transform: PageTransform, to pageID: PageID, actionName: String, undoManager: UndoManager?) async {
        guard let previous = pages.first(where: { $0.id == pageID })?.transform, previous != transform else { return }
        guard await commitTransform(transform, to: pageID) else { return }
        registerTransformUndo(restoring: previous, redoing: transform, pageID: pageID, actionName: actionName, undoManager: undoManager)
    }

    // Undo/redo: each handler registers its own inverse *synchronously*
    // while the undo manager is undoing (or redoing), so the inverse lands
    // on the correct stack; only then does it start the async store write.

    /// Advances every time this model touches the undo stack.
    ///
    /// `UndoManager.canUndo` and `canRedo` are not observable, so a view
    /// holding Undo and Redo buttons re-reads them only when one of its own
    /// inputs changes. The notifications cover an undo and a redo but **not a
    /// registration made from inside a `Task`**, which is every ink edit, so
    /// the row went on showing the state from before the stroke: Undo greyed
    /// out on the mark just drawn. This is the input it was missing — the
    /// model is the only thing that knows it has registered.
    private(set) var historyRevision = 0

    private func historyDidChange() { historyRevision &+= 1 }

    /// A fresh edit must not write into an intermediate undo/redo state.
    /// Recheck after each suspension because native shortcuts may enqueue more.
    private func finishPendingHistory() async {
        while let pending = historyTask { await pending.value }
    }

    /// All callbacks sharing the document's UndoManager must commit in request
    /// order, including mixed page creation/deletion/ink/transform history.
    private func enqueueHistory(undoManager: UndoManager?, operation: @escaping @MainActor () async -> Bool) {
        isChangingNotebookPage = true
        pendingHistory += 1
        let previous = historyTask
        let generation = historyGeneration
        historyTask = Task { @MainActor in
            await previous?.value
            defer {
                pendingHistory -= 1
                isChangingNotebookPage = pendingHistory > 0
                if pendingHistory == 0 { historyTask = nil }
            }
            guard generation == historyGeneration else { return }
            if !(await operation()) {
                historyGeneration += 1
                undoManager?.removeAllActions(withTarget: self)
                historyDidChange()
            }
        }
    }

    private func registerTransformUndo(restoring old: PageTransform, redoing new: PageTransform, pageID: PageID,
                                       actionName: String, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerTransformUndo(restoring: new, redoing: old, pageID: pageID, actionName: actionName, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) {
                    model.selectedPageID = pageID
                    return await model.commitTransform(old, to: pageID)
                }
            }
        }
        undoManager?.setActionName(actionName)
        historyDidChange()
    }

    @discardableResult
    private func commitTransform(_ transform: PageTransform, to pageID: PageID) async -> Bool {
        guard let store else { return false }
        do {
            replace(try await store.updateTransform(pageID, to: transform))
            session.didChange()
            return true
        } catch {
            presentedError = .saveFailed()
            return false
        }
    }

    // MARK: - Ink (pass 7: Apple Pencil on iPad)

    /// Objects on the selected page, for the ink canvas. Refreshed after
    /// every committed ink change, undo and redo included, so the canvas
    /// can follow along.
    private(set) var selectedPageObjects: [PageObject] = []

    func loadSelectedPageObjects() async {
        guard let store = libraryStore, let pageID = selectedPageID else {
            selectedPageObjects = []
            return
        }
        do {
            let objects = try await store.objects(on: pageID)
            if selectedPageID == pageID { selectedPageObjects = objects }
        } catch {
            presentedError = .saveFailed()
        }
    }

    /// What one ink gesture changed on a page, with what it needs to be
    /// reversed exactly (erased strokes come back, moved strokes go back).
    struct InkChange {
        let pageID: PageID
        /// New or moved objects, as saved.
        let saved: [PageObject]
        /// The moved objects as they were before.
        let replaced: [PageObject]
        let deleted: [PageObject]

        var inverse: InkChange {
            let replacedIDs = Set(replaced.map(\.id))
            return InkChange(pageID: pageID, saved: replaced + deleted,
                             replaced: saved.filter { replacedIDs.contains($0.id) },
                             deleted: saved.filter { !replacedIDs.contains($0.id) })
        }
    }

    /// Commits one ink gesture as one undo step: `saving` holds new or
    /// moved objects, `deleting` the erased ones.
    func changeInk(on pageID: PageID, saving: [PageObject], deleting: [PageObject], undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let store, !saving.isEmpty || !deleting.isEmpty else { return }
        do {
            let current = Dictionary(uniqueKeysWithValues: try await store.objects(on: pageID).map { ($0.id, $0) })
            let change = InkChange(pageID: pageID, saved: saving, replaced: saving.compactMap { current[$0.id] }, deleted: deleting)
            guard await commitInk(change) else { return }
            registerInkUndo(change.inverse, undoManager: undoManager)
        } catch {
            presentedError = .saveFailed()
        }
    }

    func addShape(to page: Page, kind: ShapeAnnotation, start: CGPoint, end: CGPoint,
                  color: RGBAColor, width: Double, fill: RGBAColor? = nil, undoManager: UndoManager?) async throws {
        try SubscriptionStore.shared.require(.markup)
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let result = try await store.addShape(to: page, kind: kind, start: start, end: end, color: color, width: width,
                                              fill: fill)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: result.objects, replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: kind.isStamp ? L10n.stampTitle : L10n.shapeTitle)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// A placed signature is ordinary editable ink; all its strokes share one
    /// undo step, with any `captions` (a printed name, today's date) placed
    /// under it as typed text in the same write.
    func placeSignature(_ signature: SavedSignature, on page: Page, target: NormalizedRect, captions: [String] = [],
                        undoManager: UndoManager?) async throws {
        try SubscriptionStore.shared.require(.signature)
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let result = try await store.placeSignature(signature, on: page, target: target, captions: captions)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: result.objects, replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.signaturePlace)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Puts typed text on a page.
    ///
    /// Nothing can place a box by hand yet, so the frame is chosen here: a
    /// band across the upper part of the page with room for a few lines.
    /// Text longer than that is clipped when drawn, which is why the height
    /// grows with the font size rather than being a fixed fraction.
    func addTextBox(to page: Page, text: String, fontSize: Double, color: RGBAColor,
                    alignment: TextBox.Alignment, undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let size = page.sourceSize
        let frame = CGRect(x: size.width * 0.1, y: size.height * 0.12,
                           width: size.width * 0.8,
                           height: Self.textBoxHeight(forFontSize: fontSize, pageHeight: size.height))
        let result = try await store.placeText(text, on: page.id, frame: frame,
                                               fontSize: fontSize, color: color,
                                               alignment: alignment)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.textBox)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Puts finished words at `frame`, in source points: the tick in a
    /// form's box. One write, one undo step.
    func placeFieldText(_ text: String, on page: Page, frame: CGRect, fontSize: Double,
                        undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let result = try await store.placeText(text, on: page.id, frame: Self.clamped(frame, within: page.sourceSize),
                                               fontSize: fontSize, color: .black, alignment: .center)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.textBox)
        await loadSelectedPageObjects()
        session.didChange()
    }

    // MARK: - Handwriting to text

    /// What reading a selection of handwriting found: the pen strokes read,
    /// exactly as they were, the lines Vision made of them, and any language
    /// the reader chose that this device cannot read, so a screen can say so.
    struct HandwritingReading: Equatable {
        let strokes: [PageObject]
        let lines: [HandwritingRecognizer.Line]
        let unreadLanguages: [String]
        var text: String { lines.map(\.text).joined(separator: "\n") }
    }

    /// The pen strokes among `objects`. Highlighter marks, text boxes and
    /// images are not handwriting, and are left out of the reading.
    nonisolated static func handwriting(in objects: [PageObject]) -> [PageObject] {
        objects.filter { object in
            guard case .ink(let stroke) = object.payload else { return false }
            return stroke.tool == .pen && !stroke.points.isEmpty
        }
    }

    /// Reads the handwriting among `objects` on this device, in the reader's
    /// recognition languages. Nothing is written. Recognition is Pro, as OCR is.
    func readHandwriting(_ objects: [PageObject]) async throws -> HandwritingReading {
        try SubscriptionStore.shared.require(.textRecognition)
        let strokes = Self.handwriting(in: objects)
        let choice = RecognitionLanguagePreference.choice()
        let ink = strokes.compactMap { object -> InkStroke? in
            if case .ink(let stroke) = object.payload { return stroke }
            return nil
        }
        let lines = try await HandwritingRecognizer(languages: choice.using).recognize(ink, priority: .someoneIsWaiting)
        return HandwritingReading(strokes: strokes, lines: lines, unreadLanguages: choice.unavailable)
    }

    /// Where the words go and how large. Kept, the handwriting stays where it
    /// is and the words go just below it (above it when there is no room
    /// below); replaced, the words take its place. The size follows the
    /// writing: Vision's line boxes, or the ink's height shared between the
    /// lines when there are none. Always wholly on the page.
    nonisolated static func handwritingTextLayout(text: String, lines: [HandwritingRecognizer.Line], ink: CGRect,
                                                 keepingInk: Bool, pageSize: CGSize) -> (frame: CGRect, fontSize: Double) {
        let rows = Double(max(1, text.split(separator: "\n", omittingEmptySubsequences: false).count))
        let heights: [Double] = lines.map { Double($0.bounds.height) }.sorted()
        let measured: Double = heights.isEmpty ? Double(ink.height) / rows * 0.7 : heights[heights.count / 2] * 0.8
        let fontSize = min(max(measured, 9), 60)
        let longest = Double(text.split(separator: "\n").map(\.count).max() ?? 0)
        let pageWidth = Double(pageSize.width), pageHeight = Double(pageSize.height)
        let width = min(max(Double(ink.width), longest * fontSize * 0.56) + fontSize, pageWidth)
        let height = min(rows * fontSize * 1.35 + fontSize * 0.6, pageHeight)
        let gap = fontSize * 0.5
        var y = keepingInk ? Double(ink.maxY) + gap : Double(ink.minY)
        if keepingInk, y + height > pageHeight { y = Double(ink.minY) - gap - height }
        y = min(max(y, 0), pageHeight - height)
        let x = min(max(Double(ink.minX), 0), pageWidth - width)
        return (CGRect(x: x, y: y, width: width, height: height), fontSize)
    }

    /// Puts the reviewed `text` on the page as a text box in the writing's
    /// colour, keeping the handwriting or taking it away, as one undo step.
    /// Refused, with nothing written, when the strokes changed after they were
    /// read.
    @discardableResult
    func convertHandwriting(_ reading: HandwritingReading, to text: String, keepingInk: Bool,
                            undoManager: UndoManager?) async throws -> PageObject {
        await finishPendingHistory()
        guard let store, let pageID = reading.strokes.first?.pageID,
              let page = pages.first(where: { $0.id == pageID }) else { throw StoreError.pageNotFound }
        let ink = reading.strokes.compactMap { object -> InkStroke? in
            if case .ink(let stroke) = object.payload { return stroke }
            return nil
        }
        guard let bounds = HandwritingRecognizer.bounds(of: ink) else { throw StoreError.invalidOrder }
        let layout = Self.handwritingTextLayout(text: text, lines: reading.lines, ink: bounds, keepingInk: keepingInk,
                                                pageSize: page.sourceSize)
        do {
            let result = try await store.convertHandwriting(on: pageID, strokes: reading.strokes, text: text,
                                                            frame: layout.frame, fontSize: layout.fontSize,
                                                            color: ink.first?.color ?? .black, keepingInk: keepingInk)
            replace(result.page)
            let change = InkChange(pageID: pageID, saved: [result.text], replaced: [], deleted: result.removed)
            registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.handwritingConvert)
            await loadSelectedPageObjects()
            session.didChange()
            return result.text
        } catch StoreError.pageObjectsChanged {
            await loadSelectedPageObjects()
            throw StoreError.pageObjectsChanged
        }
    }

    /// A text stamp on `page` as it is shown, in `placement`'s corner: an
    /// ordinary text box with a stamp style, so it moves, edits, undoes and
    /// exports like one. Its words and date are written in now, in the
    /// reader's language, and stay as written. Stamps are markup, so Pro.
    func placeStamp(_ design: StampDesign, size: StampSize, placement: StampPlacement, on page: Page,
                    date: Date = .now, undoManager: UndoManager?) async throws {
        try SubscriptionStore.shared.require(.markup)
        await finishPendingHistory()
        guard let store, page.itemID == itemID, !design.isEmpty else { throw StoreError.pageNotFound }
        let box = Self.stampBox(design, size: size, placement: placement, on: page, date: date)
        let result = try await store.placeText(box.text, on: page.id, frame: box.frame, fontSize: box.fontSize,
                                               color: box.color, alignment: box.alignment, isBold: box.isBold,
                                               stamp: box.stamp)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.textStampTitle)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// A saved picture stamp on `page` as it is shown, in `placement`'s
    /// corner, its own proportions kept: an ordinary placed image, moved,
    /// resized, undone and exported like one. Stamps are markup, so Pro.
    func placePictureStamp(_ stamp: SavedPictureStamp, size: StampSize, placement: StampPlacement, on page: Page,
                           undoManager: UndoManager?) async throws {
        try SubscriptionStore.shared.require(.markup)
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let frame = Self.pictureStampFrame(stamp, size: size, placement: placement, on: page)
        let result = try await store.placePictureStamp(stamp.id, on: page.id, frame: frame)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.textStampTitle)
        await loadSelectedPageObjects()
        session.didChange()
    }

    nonisolated static func pictureStampFrame(_ stamp: SavedPictureStamp, size: StampSize, placement: StampPlacement,
                                              on page: Page) -> CGRect {
        placement.frame(size: stamp.frameSize(size, onPageOfSize: page.geometry.pageSize), on: page.geometry)
    }

    // MARK: Your own stickers

    /// How finely a selection is drawn to keep as a sticker: four pixels to a
    /// point, so it stays sharp placed at twice its size.
    nonisolated static let stickerPixelsPerPoint: CGFloat = 4

    /// The part of the page, as it is shown, that `objects` cover, with room
    /// for the width of their strokes; nil when they cover none of it.
    nonisolated static func stickerBounds(of objects: [PageObject], on page: Page) -> CGRect? {
        let covered = objects.compactMap(\.drawnSourceBounds).map { $0.applying(page.geometry.sourceToPage) }
        guard let first = covered.first else { return nil }
        let bounds = covered.dropFirst().reduce(first) { $0.union($1) }
            .insetBy(dx: -4, dy: -4)
            .intersection(CGRect(origin: .zero, size: page.geometry.pageSize))
        return bounds.isNull || bounds.isEmpty ? nil : bounds
    }

    /// Keeps the objects in `ids` on `page` as a sticker of your own (GoodNotes
    /// calls these elements): drawn on a clear ground, cut to what they
    /// cover, and kept as a saved picture stamp — so it is in the Stamp sheet
    /// too, keeps its picture alive like one, and is Pro like one (markup).
    /// Nil when Pro is needed, after the paywall is shown.
    @discardableResult
    func saveSelectionAsSticker(_ ids: Set<PageObjectID>, on page: Page) async throws -> SavedPictureStamp? {
        guard SubscriptionStore.shared.allows(.markup) else {
            proPaywall = .markup
            return nil
        }
        guard let store = libraryStore, let renderer = session.environment?.renderer, page.itemID == itemID else {
            throw StoreError.pageNotFound
        }
        let objects = try await store.objects(on: page.id).filter { ids.contains($0.id) }
        guard let bounds = Self.stickerBounds(of: objects, on: page) else { throw StoreError.invalidPlacement }
        // As fine as the renderer allows for the whole page it draws on.
        let shown = page.geometry.pageSize
        let scale = min(Self.stickerPixelsPerPoint,
                        (CGFloat(PageRenderer.maxPixelCount) / max(shown.width * shown.height, 1)).squareRoot())
        let picture = try await renderer.renderSelection(page, objectIDs: ids, pixelsPerPoint: scale)
        let cut = CGRect(x: bounds.minX * scale, y: bounds.minY * scale, width: bounds.width * scale,
                         height: bounds.height * scale).integral
            .intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        guard let sticker = picture.cropping(to: cut), let png = Self.stickerPNG(sticker) else {
            throw StoreError.invalidPlacement
        }
        let staged = try store.assets.store(png, kind: .png, originalFilename: nil)
        return try await store.savePictureStamp(staged, pixelSize: CGSize(width: sticker.width, height: sticker.height))
    }

    /// Where a kept sticker goes on `page`, in source points: its own size
    /// (four pixels to a point), held to 60% of the page across and 40% down
    /// and to at least 48 points, centred a fifth of the way down like the
    /// app's own stickers.
    nonisolated static func savedStickerFrame(_ stamp: SavedPictureStamp, on page: Page) -> CGRect {
        let source = page.sourceSize
        var size = CGSize(width: max(stamp.pixelSize.width, 1) / stickerPixelsPerPoint,
                          height: max(stamp.pixelSize.height, 1) / stickerPixelsPerPoint)
        let fit = min(1, source.width * 0.6 / size.width, source.height * 0.4 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let grow = max(1, 48 / max(size.width, size.height))
        size = CGSize(width: min(size.width * grow, source.width), height: min(size.height * grow, source.height))
        return CGRect(x: (source.width - size.width) / 2, y: min(source.height * 0.2, source.height - size.height),
                      width: size.width, height: size.height)
    }

    /// Places a kept sticker on `page` as an ordinary placed image: moved,
    /// resized, undone and exported like one. False when Pro is needed,
    /// after the paywall is shown.
    @discardableResult
    func placeSavedSticker(_ stamp: SavedPictureStamp, on page: Page, undoManager: UndoManager?) async throws -> Bool {
        guard SubscriptionStore.shared.allows(.markup) else {
            proPaywall = .markup
            return false
        }
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let result = try await store.placePictureStamp(stamp.id, on: page.id, frame: Self.savedStickerFrame(stamp, on: page))
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.toolSticker)
        await loadSelectedPageObjects()
        session.didChange()
        return true
    }

    nonisolated static func stickerPNG(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// The text box a stamp is on `page`: its words and date line, its type
    /// size for the page, measured, and placed. The stamp sheet previews
    /// exactly this. A stamp wider than the page as shown (less its margins)
    /// gets smaller type rather than running off the page.
    nonisolated static func stampBox(_ design: StampDesign, size: StampSize, placement: StampPlacement,
                                     on page: Page, date: Date, locale: Locale = stampLocale) -> TextBox {
        let dateLine = design.includesDate
            ? date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)) : nil
        let shown = page.geometry.pageSize
        var box = design.textBox(dateLine: dateLine, fontSize: size.fontSize(on: shown))
        var measured = PageRenderer.stampSize(for: box)
        // Along the words: across the page as shown, or down it when the page is turned.
        let room = (page.geometry.rotation.swapsAxes ? shown.height : shown.width) * 0.9
        // A few rounds: the slack and the rounding up do not shrink with the type.
        for _ in 0..<4 where measured.width > room {
            box.fontSize *= Double(room / measured.width) * 0.99
            measured = PageRenderer.stampSize(for: box)
        }
        box.frame = placement.frame(size: measured, on: page.geometry)
        return box
    }

    /// The reader's language for a stamp's date, with their own region's
    /// way of writing it when the two agree (17 Nov 2026 in Britain, Nov 17,
    /// 2026 in the US).
    nonisolated static var stampLocale: Locale {
        let language = ResourceBundle.ui.preferredLocalizations.first ?? "en"
        return Locale.current.language.languageCode?.identifier == Locale(identifier: language).language.languageCode?.identifier
            ? Locale.current : Locale(identifier: language)
    }

    /// Changes a text box that is already on a page.
    ///
    /// Keeps where it is — the origin and the width it was dragged to — and
    /// only grows its **height** with the type size, because a box that moved
    /// itself when its words changed would be worse than one that clips. A
    /// stamp is measured again instead, so its border still fits its words.
    func editTextBox(_ object: PageObject, on page: Page, text: String, fontSize: Double,
                     color: RGBAColor, alignment: TextBox.Alignment,
                     undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID, object.pageID == page.id,
              case .text(let box) = object.payload else { throw StoreError.pageNotFound }
        var frame = CGRect(x: box.frame.minX, y: box.frame.minY, width: box.frame.width,
                           height: Self.textBoxHeight(forFontSize: fontSize,
                                                      pageHeight: page.sourceSize.height))
        if box.stamp != nil {
            var edited = box
            edited.text = text
            edited.fontSize = fontSize
            frame = CGRect(origin: box.frame.origin, size: PageRenderer.stampSize(for: edited))
        }
        let result = try await store.updateText(object, text: text, frame: frame,
                                                fontSize: fontSize, color: color,
                                                alignment: alignment)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [object], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.textBoxEdit)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Saves the native editor's exact source-space draft after a durable,
    /// guarded mutation. Failed writes propagate so the draft stays editable.
    @discardableResult
    func saveInlineText(_ box: TextBox, replacing original: PageObject?, on page: Page,
                        undoManager: UndoManager?) async throws -> PageObject {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let result: (page: Page, object: PageObject)
        if let original {
            guard original.pageID == page.id, case .text = original.payload else {
                throw StoreError.pageObjectsChanged
            }
            result = try await store.updateText(original, text: box.text, frame: box.frame,
                fontSize: box.fontSize, color: box.color, alignment: box.alignment,
                fontFamily: box.fontFamily, isBold: box.isBold, isItalic: box.isItalic,
                preserveWhitespace: true, callout: .some(box.callout))
        } else {
            result = try await store.placeText(box.text, on: page.id, frame: box.frame,
                fontSize: box.fontSize, color: box.color, alignment: box.alignment,
                fontFamily: box.fontFamily, isBold: box.isBold, isItalic: box.isItalic,
                preserveWhitespace: true, callout: box.callout)
        }
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object],
                               replaced: original.map { [$0] } ?? [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager,
                        actionName: original == nil ? L10n.textBox : L10n.textBoxEdit)
        await loadSelectedPageObjects()
        session.didChange()
        return result.object
    }

    /// Explicit deletion also guards the exact saved object, so clearing a
    /// draft cannot remove text that another window has changed meanwhile.
    func deleteInlineText(_ object: PageObject, undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, case .text = object.payload,
              let page = try await store.page(object.pageID), page.itemID == itemID else {
            throw StoreError.pageNotFound
        }
        replace(try await store.applyInkChanges(on: object.pageID, saving: [], replacing: [], deleting: [object]))
        let change = InkChange(pageID: object.pageID, saved: [], replaced: [], deleted: [object])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.textBoxEdit)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// How tall a box has to be for type of this size, in source points.
    ///
    /// Three lines' worth, or a page-relative minimum, whichever is more.
    /// Shared by placing and editing so a box does not change shape the first
    /// time someone touches it.
    nonisolated static func textBoxHeight(forFontSize fontSize: Double, pageHeight: Double) -> Double {
        max(fontSize * 3, pageHeight * 0.12)
    }

    /// Removes the strokes an eraser drag touched, as one undoable step.
    ///
    /// Whole strokes, not parts of them: see `MacInkCanvas.strokesHit`.
    func eraseInk(_ objects: [PageObject], on page: Page, undoManager: UndoManager?) async throws {
        guard !objects.isEmpty else { return }
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        replace(try await store.applyInkChanges(on: page.id, saving: [], replacing: [],
                                                deleting: objects))
        let change = InkChange(pageID: page.id, saved: [], replaced: [], deleted: objects)
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.inkEraser)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// One circular eraser gesture, guarded against concurrent edits and
    /// recorded as one reversible change. Split pieces remain editable ink.
    func eraseInk(_ objects: [PageObject], on page: Page, path: [CGPoint], diameter: Double,
                  mode: InkEraserMode, undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let ordered = objects.sorted { $0.zKey < $1.zKey }
        var saving: [PageObject] = [], replacing: [PageObject] = [], deleting: [PageObject] = []
        for (index, object) in ordered.enumerated() {
            guard case .ink(let ink) = object.payload else { continue }
            let pieces = mode == .stroke
                ? (InkEraser.hits(ink, path: path, radius: diameter / 2) ? [] : [ink])
                : InkEraser.fragments(of: ink, path: path, diameter: diameter)
            guard pieces != [ink] else { continue }
            if pieces.isEmpty { deleting.append(object); continue }
            replacing.append(object)
            var previous = object.zKey
            let next = index + 1 < ordered.count ? ordered[index + 1].zKey : nil
            for (part, piece) in pieces.enumerated() {
                var updated = object
                if part > 0 {
                    previous = try SortKey.between(previous, next)
                    // A piece cut off a linked stroke still leads where it did.
                    updated = PageObject(pageID: page.id, zKey: previous, payload: .ink(piece), modifiedAt: Date(),
                                         link: object.link)
                } else {
                    updated.payload = .ink(piece); updated.modifiedAt = Date()
                }
                saving.append(updated)
            }
        }
        guard !saving.isEmpty || !deleting.isEmpty else { return }
        replace(try await store.applyInkChanges(on: page.id, saving: saving, replacing: replacing,
                                                deleting: deleting, expectedPage: page))
        let change = InkChange(pageID: page.id, saved: saving, replaced: replacing, deleted: deleting)
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.inkEraser)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Puts an image on a page.
    ///
    /// The bytes are staged durably first and the row that references them is
    /// written in the same transaction by `placeImage`, so the housekeeping
    /// sweep cannot take the file in between.
    func addImage(_ data: Data, named filename: String?, to page: Page, frame placement: CGRect? = nil,
                  undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        // The project's own sniffer, so what is stored is what the bytes
        // are rather than what a filename claimed.
        guard let kind = FileTypeSniffer.kind(of: data), kind.isDrawableImage else {
            throw StoreError.invalidPlacement
        }
        let staged = try store.assets.store(data, kind: kind, originalFilename: filename)
        let frame = placement ?? Self.imageFrame(pixels: Self.pixelSize(of: data), on: page)
        let result = try await store.placeImage(staged, on: page.id, frame: frame)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.insertImage)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Where a sticker lands: a sixth of the page's shorter side, square, in
    /// the upper middle. A photo fills half the page because it is the point
    /// of the page; a sticker is a mark on it, and one that arrived photo-sized
    /// would have to be shrunk every single time.
    nonisolated static func stickerFrame(on page: Page) -> CGRect {
        let source = page.sourceSize
        let side = max(min(source.width, source.height) * 0.16, 1)
        return CGRect(x: (source.width - side) / 2, y: source.height * 0.2, width: side, height: side)
    }

    /// A horizontal rule across the page, as a stroke in source space.
    ///
    /// Laid out on the page as it is shown — cropped and turned — and mapped
    /// back through `PageGeometry`, so it is level on the page the reader sees
    /// and not on the scan underneath it.
    nonisolated static func dividerStroke(on page: Page, color: RGBAColor, width: Double) -> InkStroke {
        let size = page.geometry.pageSize
        let ends = [CGPoint(x: size.width * 0.1, y: size.height * 0.3), CGPoint(x: size.width * 0.9, y: size.height * 0.3)]
        return InkStroke(tool: .pen, color: color, width: width, points: ends.map {
            let source = $0.applying(page.geometry.pageToSource)
            return InkPoint(x: source.x, y: source.y)
        })
    }

    /// The image's own pixel dimensions, or nil when they cannot be read.
    ///
    /// Orientation is taken into account: a photo stored sideways reports the
    /// size it is *shown* at, which is the shape the frame has to match.
    nonisolated static func pixelSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        // 5...8 are the quarter turns, which swap the shown dimensions.
        return orientation >= 5 ? CGSize(width: height, height: width)
                                : CGSize(width: width, height: height)
    }

    /// Where a newly placed image goes: across the upper middle of the page,
    /// **keeping its own proportions** so a photo is not squashed. Nothing can
    /// place one by hand yet, and it can be dragged afterwards.
    nonisolated static func imageFrame(pixels: CGSize?, on page: Page) -> CGRect {
        let source = page.sourceSize
        let box = CGSize(width: source.width * 0.5, height: source.height * 0.4)
        let pixels = pixels ?? box
        let scale = min(box.width / max(pixels.width, 1), box.height / max(pixels.height, 1))
        let size = CGSize(width: max(pixels.width * scale, 1), height: max(pixels.height * scale, 1))
        return CGRect(x: (source.width - size.width) / 2, y: source.height * 0.15,
                      width: size.width, height: size.height)
    }

    /// Saves one drawn stroke on top of what the page already holds.
    ///
    /// The Mac canvas's way in. iOS does not use it: PencilKit hands over a
    /// whole drawing to reconcile, which `InkCanvas` does.
    func addInkStroke(_ stroke: InkStroke, to page: Page, undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let top = selectedPageObjects.filter { $0.pageID == page.id }.map(\.zKey).max()
        let object = PageObject(pageID: page.id, zKey: try SortKey.between(top, nil),
                                payload: .ink(stroke), modifiedAt: Date())
        replace(try await store.applyInkChanges(on: page.id, saving: [object],
                                                replacing: [], deleting: []))
        let change = InkChange(pageID: page.id, saved: [object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.undoInk)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Moves a placed mark to a new frame in source space.
    ///
    /// Only a text box or a placed image: ink is moved by the drawing canvas's
    /// own lasso, and a page comment has no frame to move. Goes through
    /// `applyInkChanges` so the write is refused if the object changed under
    /// it, and so undo works the same way it does for everything else.
    func moveObject(_ object: PageObject, to frame: CGRect, undoManager: UndoManager?) async throws {
        try await setFrame(of: object, to: frame, actionName: L10n.moveObject, undoManager: undoManager)
    }

    /// Same write as a move — only the frame changes either way — with its own
    /// name, so the Edit menu says which of the two is being undone.
    func resizeObject(_ object: PageObject, to frame: CGRect, undoManager: UndoManager?) async throws {
        try await setFrame(of: object, to: frame, actionName: L10n.resizeObject, undoManager: undoManager)
    }

    private func setFrame(of object: PageObject, to frame: CGRect, actionName: String,
                          undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, let page = selectedPage, object.pageID == page.id else {
            throw StoreError.pageNotFound
        }
        guard let moved = Self.moved(object, to: frame) else { return }
        replace(try await store.applyInkChanges(on: page.id, saving: [moved],
                                                replacing: [object], deleting: []))
        let change = InkChange(pageID: page.id, saved: [moved], replaced: [object], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: actionName)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// The object with a new frame, or nil for a kind this does not move.
    nonisolated static func moved(_ object: PageObject, to frame: CGRect) -> PageObject? {
        var moved = object
        switch object.payload {
        case .text(var box):
            box.frame = frame
            moved.payload = .text(box)
        case .image(var image):
            image.frame = frame
            moved.payload = .image(image)
        case .ink, .comment:
            return nil
        }
        moved.modifiedAt = Date()
        return moved
    }

    /// Moves the exact mixed selection captured when a gesture began.
    /// `delta` is already clamped by the selection overlay in source space.
    func moveSelection(_ expected: [PageObject], on page: Page, by delta: CGPoint,
                       undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        guard delta.x.isFinite, delta.y.isFinite else { throw StoreError.invalidPlacement }
        guard !expected.isEmpty, delta != .zero else { return }
        let timestamp = Date()
        let moved = try expected.map { object -> PageObject in
            var result: PageObject
            switch object.payload {
            case .ink:
                guard let translated = Self.translated(object, by: delta),
                      case .ink(let stroke) = translated.payload,
                      stroke.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
                    throw StoreError.invalidPlacement
                }
                result = translated
            case .text(let box):
                guard let translated = Self.moved(object, to: box.frame.offsetBy(dx: delta.x, dy: delta.y)) else {
                    throw StoreError.pageObjectsChanged
                }
                result = translated
            case .image(let image):
                guard let translated = Self.moved(object, to: image.frame.offsetBy(dx: delta.x, dy: delta.y)) else {
                    throw StoreError.pageObjectsChanged
                }
                result = translated
            case .comment:
                throw StoreError.pageObjectsChanged
            }
            let frame: CGRect?
            switch result.payload {
            case .text(let box): frame = box.frame
            case .image(let image): frame = image.frame
            case .ink, .comment: frame = nil
            }
            if let frame {
                guard frame.width > 0, frame.height > 0,
                      [frame.minX, frame.minY, frame.maxX, frame.maxY, frame.width, frame.height].allSatisfy(\.isFinite) else {
                    throw StoreError.invalidPlacement
                }
            }
            result.modifiedAt = timestamp
            return result
        }
        replace(try await store.applyInkChanges(on: page.id, saving: moved,
                                               replacing: expected, deleting: [], expectedPage: page))
        let change = InkChange(pageID: page.id, saved: moved, replaced: expected, deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.moveObject)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Moves handwriting, as one undoable step.
    ///
    /// Takes the objects' **ids** and reads their current state here rather
    /// than trusting what the canvas was holding: between selecting a stroke
    /// and dragging it the page may have been undone underneath, and
    /// `applyInkChanges` refuses a write whose `replacing` no longer matches.
    func moveInk(_ ids: [PageObjectID], on page: Page, by delta: CGPoint,
                 undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let wanted = Set(ids)
        let current = selectedPageObjects.filter { wanted.contains($0.id) && $0.pageID == page.id }
        let moved = current.compactMap { Self.translated($0, by: delta) }
        guard moved.count == current.count, !moved.isEmpty else { return }
        replace(try await store.applyInkChanges(on: page.id, saving: moved,
                                                replacing: current, deleting: []))
        let change = InkChange(pageID: page.id, saved: moved, replaced: current, deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.moveInk)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// A stroke shifted across the page, or nil for a kind with no points.
    ///
    /// Every point moves and nothing else changes — the same id, so undo sees
    /// one mark moved rather than one deleted and another added, and the same
    /// `widthScale` and `time` per point, so pressure and timing recorded by
    /// an Apple Pencil survive being moved on a Mac.
    nonisolated static func translated(_ object: PageObject, by delta: CGPoint) -> PageObject? {
        guard case .ink(var stroke) = object.payload else { return nil }
        stroke.points = stroke.points.map {
            InkPoint(x: $0.x + delta.x, y: $0.y + delta.y, widthScale: $0.widthScale, time: $0.time)
        }
        var moved = object
        moved.payload = .ink(stroke)
        moved.modifiedAt = Date()
        return moved
    }

    /// A drag measured in view points, as a distance in source points.
    ///
    /// Through the page's own transform rather than past it: two points
    /// converted and subtracted, so a rotated or flipped page moves a mark the
    /// way it looks rather than the way a bare division by the scale would.
    nonisolated static func sourceDelta(of viewTranslation: CGSize,
                                        sourceToView: CGAffineTransform) -> CGPoint {
        let viewToSource = sourceToView.inverted()
        let moved = CGPoint(x: viewTranslation.width, y: viewTranslation.height).applying(viewToSource)
        let origin = CGPoint.zero.applying(viewToSource)
        return CGPoint(x: moved.x - origin.x, y: moved.y - origin.y)
    }

    /// A drag of a lassoed selection, cut back so the selection stays inside
    /// the part of the page that is actually shown.
    ///
    /// Stricter than `clamped`, which lets a frame hang over an edge: the
    /// lasso only takes a stroke it can enclose **wholly**, so handwriting
    /// with a tail outside could never be selected again, and would be stuck
    /// there. `region` is the crop rather than the whole source for the same
    /// reason — the canvas covers only what the crop leaves, so ink dragged
    /// under it is as unreachable as ink dragged off the page. A selection
    /// already larger than the region cannot satisfy both edges, and then it
    /// is left alone rather than pinned.
    nonisolated static func clampedTranslation(of bounds: CGRect, by delta: CGPoint,
                                               within region: CGRect) -> CGPoint {
        func clamp(_ value: Double, _ lowest: Double, _ highest: Double) -> Double {
            highest >= lowest ? min(max(value, lowest), highest) : value
        }
        return CGPoint(x: clamp(delta.x, region.minX - bounds.minX, region.maxX - bounds.maxX),
                       y: clamp(delta.y, region.minY - bounds.minY, region.maxY - bounds.maxY))
    }

    /// Keeps a dragged frame from being lost off the edge of the page.
    ///
    /// Not clamped to sit fully on the page — hanging over an edge is a
    /// legitimate thing to want, and drawing clips it — but the origin stays
    /// inside, so a mark can always be found and dragged back.
    nonisolated static func clamped(_ frame: CGRect, within source: CGSize) -> CGRect {
        CGRect(x: min(max(frame.minX, 0), max(source.width - 1, 0)),
               y: min(max(frame.minY, 0), max(source.height - 1, 0)),
               width: frame.width, height: frame.height)
    }

    func addTextMarkup(_ snapshot: PageRecognition, lineIndices: Set<Int>, style: TextMarkupStyle, color: RGBAColor? = nil,
                       undoManager: UndoManager?) async throws {
        try SubscriptionStore.shared.require(.markup)
        await finishPendingHistory()
        guard let store else { throw StoreError.pageNotFound }
        let result = try await store.addTextMarkup(snapshot, lineIndices: lineIndices, style: style, color: color)
        replace(result.page)
        let change = InkChange(pageID: result.page.id, saved: result.objects, replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.annotateText)
        await loadSelectedPageObjects()
        session.didChange()
    }

    func editInk(on page: Page, objects: [PageObject], edit: InkEdit, undoManager: UndoManager?,
                 actionName: String? = nil) async throws {
        await finishPendingHistory()
        guard let store else { throw StoreError.pageNotFound }
        let result = try await store.editInk(on: page.id, expectedRevision: page.revision, objects: objects, edit: edit)
        replace(result.page)
        let removing: Bool
        if case .remove = edit { removing = true } else { removing = false }
        let change = InkChange(pageID: page.id, saved: result.saved,
                               replaced: removing ? [] : result.previous, deleted: removing ? result.previous : [])
        registerInkUndo(change.inverse, undoManager: undoManager,
                        actionName: actionName ?? (removing ? L10n.markupRemove : L10n.markupRecolor))
        await loadSelectedPageObjects()
        session.didChange()
    }

    // MARK: - Editing a PDF's own text

    /// Replaces the selected words of a page — one box per selected line in
    /// `lineBoxes` — with a text box holding `text` in their own place, size
    /// and nearest style, over patches that hide the old words (`TextEdit`).
    /// One undo step. Returns the box, which the caller opens in the inline
    /// editor so the words can be retyped; nil when Pro is needed, after the
    /// paywall is shown.
    func editText(on page: Page, text: String, lineBoxes: [NormalizedRect],
                  undoManager: UndoManager?) async throws -> PageObject? {
        // Changing a page's words is markup, as highlighting them is.
        guard SubscriptionStore.shared.allows(.markup) else {
            proPaywall = .markup
            return nil
        }
        await finishPendingHistory()
        guard let store, let renderer = session.environment?.renderer, page.itemID == itemID,
              !lineBoxes.isEmpty, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw StoreError.pageNotFound }
        let box = try await renderer.textEditProposal(for: page, text: text, lineBoxes: lineBoxes)
        let result = try await store.placeTextEdit(box, on: page.id, expectedPage: page)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: [result.object], replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.textEditAction)
        await loadSelectedPageObjects()
        session.didChange()
        return result.object
    }

    /// Edits a picture inside a PDF page, one undo step: a patch over its
    /// place and, when `lifting`, the picture above it as a placed image that
    /// can be moved and resized (Edit Picture); without, the patch alone
    /// (Remove Picture). Returns the lifted picture, for the page to select;
    /// nil when removing, or when Pro is needed, after the paywall is shown.
    func editPicture(on page: Page, picture: NormalizedRect, lifting: Bool,
                     undoManager: UndoManager?) async throws -> PageObject? {
        guard SubscriptionStore.shared.allows(.markup) else {
            proPaywall = .markup
            return nil
        }
        await finishPendingHistory()
        guard let store, let renderer = session.environment?.renderer, page.itemID == itemID else {
            throw StoreError.pageNotFound
        }
        let lift = try await renderer.pictureLift(for: page, picture: picture)
        let staged = lifting ? try store.assets.store(lift.png, kind: .png, originalFilename: nil) : nil
        let result = try await store.placePictureEdit(on: page.id, cover: lift.cover,
                                                      lifted: staged.map { ($0, lift.frame) }, expectedPage: page)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: result.objects, replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager,
                        actionName: lifting ? L10n.pictureEdit : L10n.pictureRemove)
        await loadSelectedPageObjects()
        session.didChange()
        return result.objects.last { if case .image = $0.payload { true } else { false } }
    }

    // MARK: - Measuring

    /// Places a measurement on `page`: its line or outline, ticks at a
    /// distance's ends, and its label — the length or area at `scale`, in the
    /// reader's language — as ordinary marks in one write and one undo step.
    /// `points` are in source space; a distance takes the first two, a
    /// perimeter at least two, an area at least three.
    func addMeasurement(_ kind: MeasureKind, points: [CGPoint], scale: MeasureScale, color: RGBAColor,
                        on page: Page, undoManager: UndoManager?, locale: Locale = .current) async throws {
        try SubscriptionStore.shared.require(.markup)
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let needed = kind == .area ? 3 : 2
        guard scale.isValid, points.count >= needed, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
            throw StoreError.invalidPlacement
        }
        let used = kind == .distance ? Array(points.prefix(2)) : points
        let label = kind == .area
            ? Measure.label(scale.realArea(ofSquarePoints: Measure.area(used)), unit: scale.realUnit, isArea: true, locale: locale)
            : Measure.label(scale.realLength(ofPoints: Measure.length(used, closed: false)), unit: scale.realUnit,
                            isArea: false, locale: locale)
        let marks = Measure.marks(kind: kind, points: used, label: label, color: color)
        var key = try await store.objects(on: page.id).last?.zKey
        var objects: [PageObject] = []
        for payload in marks.strokes.map(PageObject.Payload.ink) + [.text(marks.label)] {
            let next = try SortKey.between(key, nil)
            key = next
            objects.append(PageObject(pageID: page.id, zKey: next, payload: payload, modifiedAt: Date()))
        }
        replace(try await store.applyInkChanges(on: page.id, saving: objects, replacing: [], deleting: [],
                                                expectedPage: page))
        let change = InkChange(pageID: page.id, saved: objects, replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: L10n.measure)
        await loadSelectedPageObjects()
        session.didChange()
    }

    // MARK: - Lasso editing

    /// How far a duplicate, or a paste onto the page its originals still lie
    /// on, is laid from them, in page points: enough to see both.
    nonisolated static let copyOffset = CGPoint(x: 20, y: 20)

    /// Takes a lassoed selection off the page, as one undo step. Text boxes
    /// and images go with the ink; undo puts every one back as it was.
    func deleteSelection(_ objects: [PageObject], on page: Page, undoManager: UndoManager?) async throws {
        try await editInk(on: page, objects: objects, edit: .remove, undoManager: undoManager,
                          actionName: L10n.selectionDelete)
    }

    /// Keeps the selection for pasting, leaving the page as it is.
    func copySelection(_ objects: [PageObject], on page: Page) {
        MarkupClipboard.shared.copy(objects, from: page)
    }

    /// Keeps the selection for pasting and takes it off the page. The
    /// clipboard is filled only once the removal is saved, so a cut that
    /// fails leaves both the page and the clipboard as they were.
    func cutSelection(_ objects: [PageObject], on page: Page, undoManager: UndoManager?) async throws {
        try await editInk(on: page, objects: objects, edit: .remove, undoManager: undoManager,
                          actionName: L10n.selectionCut)
        MarkupClipboard.shared.copy(objects, from: page)
    }

    /// Gives the ink in a selection a new colour, as one undo step. Text boxes
    /// and images are left as they are: a picture has no colour, and a text
    /// box's is set where it is typed.
    func recolorSelection(_ objects: [PageObject], to color: RGBAColor, on page: Page,
                          undoManager: UndoManager?) async throws {
        let ink = objects.filter { if case .ink = $0.payload { true } else { false } }
        guard !ink.isEmpty else { return }
        try await editInk(on: page, objects: ink, edit: .recolor(color), undoManager: undoManager,
                          actionName: L10n.markupRecolor)
    }

    /// Lays a copy of the selection just below and to the right of it on the
    /// same page, as one undo step, and returns the copies so the lasso can
    /// hold them in place of the originals.
    @discardableResult
    func duplicateSelection(_ objects: [PageObject], on page: Page,
                            undoManager: UndoManager?) async throws -> [PageObject] {
        let copies = try Self.laidOut(SelectionEdits.copies(of: objects, from: page.geometry, onto: page.geometry,
                                                            pageID: page.id, shiftedBy: Self.copyOffset))
        return try await placeCopies(copies, on: page, actionName: L10n.selectionDuplicate, undoManager: undoManager)
    }

    /// Lays what was last copied or cut on `page`, where it sat on its own
    /// page as the reader saw it — moved aside when its originals are still
    /// lying exactly there, or the copy would hide under them. Returns the
    /// copies, or nothing when there is nothing to paste.
    @discardableResult
    func paste(on page: Page, undoManager: UndoManager?) async throws -> [PageObject] {
        guard let content = MarkupClipboard.shared.content, let store else { return [] }
        let onPage = Set(try await store.objects(on: page.id))
        let underneath = content.pageID == page.id && content.objects.contains { onPage.contains($0) }
        let copies = try Self.laidOut(SelectionEdits.copies(of: content.objects, from: content.geometry,
                                                            onto: page.geometry, pageID: page.id,
                                                            shiftedBy: underneath ? Self.copyOffset : .zero))
        return try await placeCopies(copies, on: page, actionName: L10n.selectionPaste, undoManager: undoManager)
    }

    /// Makes a selection larger or smaller about `anchor`, in page points, as
    /// one undo step. The factor is held so the selection stays on the page
    /// and large enough to lasso again.
    func scaleSelection(_ expected: [PageObject], on page: Page, by factor: Double, about anchor: CGPoint,
                        undoManager: UndoManager?) async throws {
        let changed = try Self.laidOut(SelectionEdits.scaled(expected, by: factor, about: anchor, in: page.geometry))
        try await commitSelectionChange(expected, changed, on: page, actionName: L10n.selectionResize,
                                        undoManager: undoManager)
    }

    /// Turns a selection of ink about its centre, clockwise for a positive
    /// angle as the reader sees it, as one undo step.
    func rotateSelection(_ expected: [PageObject], on page: Page, by radians: Double,
                         undoManager: UndoManager?) async throws {
        let changed = try Self.laidOut(SelectionEdits.rotated(expected, by: radians, in: page.geometry))
        try await commitSelectionChange(expected, changed, on: page, actionName: L10n.selectionRotate,
                                        undoManager: undoManager)
    }

    /// Whether the lasso can turn a selection: only ink stores no frame that
    /// would have to stay upright.
    nonisolated static func canRotate(_ objects: [PageObject]) -> Bool {
        !objects.isEmpty && objects.allSatisfy { if case .ink = $0.payload { true } else { false } }
    }

    // MARK: - Links on marks

    /// Links a lassoed selection to a page or a web address, or takes its
    /// link away with nil, as one undo step. The marks share one badge.
    func linkSelection(_ expected: [PageObject], to target: PageLink.Target?, on page: Page,
                       undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        guard !expected.isEmpty else { return }
        let result = try await store.setLink(target, on: expected, expectedPage: page)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: result.objects, replaced: expected, deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager,
                        actionName: target == nil ? L10n.markLinkRemove : L10n.markLinkAction)
        await loadSelectedPageObjects()
        session.didChange()
    }

    /// Where a link on a mark leads, as it is now.
    enum MarkLinkDestination: Equatable {
        /// A page of this document.
        case page(PageID)
        /// A page of another document, to open there.
        case otherDocument(ItemID, PageID)
        /// An address outside the library, asked about before it opens.
        case web(URL)
        /// The page is deleted or in Recently Deleted, or the address is one
        /// PaperTack will not open.
        case missing
    }

    func destination(of link: MarkLink) async -> MarkLinkDestination {
        switch link.target {
        case .url(let url):
            return MarkLink.isFollowable(url) ? .web(url) : .missing
        case .page(let id):
            if pages.contains(where: { $0.id == id }) { return .page(id) }
            guard let store = libraryStore, let found = try? await store.linkedPage(id) else { return .missing }
            return found.item.id == itemID ? .page(id) : .otherDocument(found.item.id, id)
        }
    }

    /// What a link says to the reader: its page, its document's name too when
    /// it is another's, or its address.
    func describe(_ link: MarkLink) async -> String {
        switch link.target {
        case .url(let url):
            return L10n.linkToAddress(url.absoluteString)
        case .page(let id):
            if let index = pages.firstIndex(where: { $0.id == id }) { return L10n.linkToPage(index + 1) }
            guard let store = libraryStore, let found = try? await store.linkedPage(id) else { return L10n.markLinkMissing }
            return L10n.markLinkToDocumentPage(found.number, found.item.name)
        }
    }

    /// The documents and notebooks a link may lead into, this one first.
    func linkableDocuments() async -> [PaperTackCore.LibraryItem] {
        guard let store = libraryStore, let all = try? await store.items(in: .all) else { return item.map { [$0] } ?? [] }
        let others = all.map(\.item).filter { $0.kind != .file && $0.id != itemID }
        return (item.map { [$0] } ?? []) + others
    }

    /// The pages of a document a link may lead to, in order.
    func linkablePages(of id: ItemID) async -> [Page] {
        if id == itemID { return pages }
        return (try? await libraryStore?.pages(of: id)) ?? []
    }

    /// A selection edit's result, or the store's own refusal for one that
    /// cannot be made, so every caller already knows how to report it.
    private nonisolated static func laidOut(_ result: @autoclosure () throws -> [PageObject]) throws -> [PageObject] {
        do { return try result() } catch is SelectionEdits.Failure { throw StoreError.invalidPlacement }
    }

    private func commitSelectionChange(_ expected: [PageObject], _ changed: [PageObject], on page: Page,
                                       actionName: String, undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        // A handle dragged back to where it started, or held at the page's
        // edge, changes nothing and leaves no undo step.
        guard !expected.isEmpty, changed.map(\.payload) != expected.map(\.payload) else { return }
        replace(try await store.applyInkChanges(on: page.id, saving: changed, replacing: expected,
                                                deleting: [], expectedPage: page))
        let change = InkChange(pageID: page.id, saved: changed, replaced: expected, deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: actionName)
        await loadSelectedPageObjects()
        session.didChange()
    }

    private func placeCopies(_ copies: [PageObject], on page: Page, actionName: String,
                             undoManager: UndoManager?) async throws -> [PageObject] {
        await finishPendingHistory()
        guard let store, page.itemID == itemID else { throw StoreError.pageNotFound }
        let result = try await store.placeCopies(copies, on: page.id, expectedPage: page)
        replace(result.page)
        let change = InkChange(pageID: page.id, saved: result.objects, replaced: [], deleted: [])
        registerInkUndo(change.inverse, undoManager: undoManager, actionName: actionName)
        await loadSelectedPageObjects()
        session.didChange()
        return result.objects
    }

    private func registerInkUndo(_ change: InkChange, undoManager: UndoManager?, actionName: String = L10n.undoInk) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerInkUndo(change.inverse, undoManager: undoManager, actionName: actionName)
                model.enqueueHistory(undoManager: undoManager) {
                    model.selectedPageID = change.pageID
                    return await model.commitInk(change)
                }
            }
        }
        undoManager?.setActionName(actionName)
        historyDidChange()
    }

    @discardableResult
    private func commitInk(_ change: InkChange) async -> Bool {
        guard let store else { return false }
        do {
            replace(try await store.applyInkChanges(on: change.pageID, saving: change.saved,
                                                  replacing: change.replaced, deleting: change.deleted))
            if selectedPageID == change.pageID { selectedPageObjects = try await store.objects(on: change.pageID) }
            session.didChange()
            return true
        } catch StoreError.pageObjectsChanged {
            await load()
            await loadSelectedPageObjects()
            presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.markupChanged)
            return false
        } catch {
            presentedError = .saveFailed()
            return false
        }
    }

    // MARK: - Page order

    func movePages(from offsets: IndexSet, to destination: Int, undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard offsets.count == 1, let from = offsets.first else { return }
        // List's destination counts the moved row; convert to a final index.
        let target = destination > from ? destination - 1 : destination
        await movePage(at: from, to: target, undoManager: undoManager)
    }

    func moveSelected(by delta: Int, undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let index = selectedIndex else { return }
        await movePage(at: index, to: index + delta, undoManager: undoManager)
    }

    private func movePage(at from: Int, to target: Int, undoManager: UndoManager?) async {
        guard await commitMove(at: from, to: target) else { return }
        registerMoveUndo(from: target, to: from, undoManager: undoManager)
    }

    private func registerMoveUndo(from: Int, to target: Int, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerMoveUndo(from: target, to: from, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) { await model.commitMove(at: from, to: target) }
            }
        }
        undoManager?.setActionName(L10n.undoMovePage)
    }

    @discardableResult
    private func commitMove(at from: Int, to target: Int) async -> Bool {
        guard let store, pages.indices.contains(from), pages.indices.contains(target), from != target else { return false }
        do {
            try await store.movePage(pages[from].id, toIndex: target)
            pages = try await store.pages(of: itemID)
            session.didChange()
            return true
        } catch {
            presentedError = .saveFailed()
            return false
        }
    }

    /// Copies a complete editable page in one transaction and one history step.
    /// One new document per page, named after this one. This document is
    /// left exactly as it is; the new ones go beside it in the library.
    /// Returns how many were made, or nil when nothing was done.
    func split() async -> Int? {
        guard SubscriptionStore.shared.allows(.pageTools) else {
            proPaywall = .pageTools
            return nil
        }
        guard let store, pages.count > 1, let name = item?.name else { return nil }
        do {
            let made = try await store.splitItem(itemID) { page, _ in L10n.splitPageName(name, page) }
            session.didChange()
            return made.count
        } catch {
            presentedError = .saveFailed()
            return nil
        }
    }

    func duplicateSelectedPage(undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard let store, let selectedPageID else { throw StoreError.pageNotFound }
        isChangingNotebookPage = true
        defer { isChangingNotebookPage = pendingHistory > 0 }
        let change = try await store.duplicatePages([selectedPageID], in: itemID, after: selectedPageID)
        registerDuplicateUndo(DuplicateUndoStep(change), undoManager: undoManager)
        self.selectedPageID = change.pages.first?.id
        await load()
        await loadSelectedPageObjects()
        session.didChange()
    }

    @MainActor private final class DuplicateUndoStep {
        var change: LibraryStore.PageDuplicationChange?
        init(_ change: LibraryStore.PageDuplicationChange? = nil) { self.change = change }
    }

    private func registerDuplicateUndo(_ step: DuplicateUndoStep, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                let inverse = DuplicateUndoStep()
                model.registerDuplicateUndo(inverse, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) {
                    do {
                        guard let store = model.store, let change = step.change else { throw StoreError.pageNotFound }
                        let result = try await store.toggleDuplicatedPages(change)
                        inverse.change = result
                        if !result.isDeleted { model.selectedPageID = result.pages.first?.id }
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.session.didChange()
                        return true
                    } catch {
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.notebookPageChanged)
                        return false
                    }
                }
            }
        }
        undoManager?.setActionName(L10n.duplicate)
        historyDidChange()
    }

    // MARK: - Deletion

    func deleteSelectedPage(undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let page = selectedPage, let deleted = await commitDelete([page.id]) else { return }
        registerDeleteUndo(deleted, undoManager: undoManager)
    }

    /// Deletes several pages as one step, undone and redone together, as the
    /// cleanup does after someone confirms. Refuses to empty the document.
    func deletePages(_ ids: [PageID], undoManager: UndoManager?) async -> Bool {
        await finishPendingHistory()
        let wanted = Set(ids)
        guard !wanted.isEmpty, pages.contains(where: { !wanted.contains($0.id) }),
              let deleted = await commitDelete(ids) else { return false }
        registerDeleteUndo(deleted, undoManager: undoManager)
        return true
    }

    private func registerDeleteUndo(_ deleted: [LibraryStore.DeletedPage], undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerRestoreUndo(deleted, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) { await model.commitRestore(deleted) }
            }
        }
        undoManager?.setActionName(L10n.undoDeletePage)
    }

    private func registerRestoreUndo(_ deleted: [LibraryStore.DeletedPage], undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerDeleteUndo(deleted, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) { await model.commitDelete(deleted.map(\.page.id)) != nil }
            }
        }
        undoManager?.setActionName(L10n.undoDeletePage)
    }

    @discardableResult
    private func commitDelete(_ ids: [PageID]) async -> [LibraryStore.DeletedPage]? {
        guard let store else { return nil }
        let index = selectedIndex ?? 0
        do {
            let deleted = try await store.deletePages(ids)
            pages = try await store.pages(of: itemID)
            if !pages.contains(where: { $0.id == selectedPageID }) {
                selectedPageID = pages.indices.contains(index) ? pages[index].id : pages.last?.id
            }
            session.didChange()
            return deleted
        } catch {
            presentedError = .saveFailed()
            return nil
        }
    }

    private func commitRestore(_ deleted: [LibraryStore.DeletedPage]) async -> Bool {
        guard let store else { return false }
        do {
            try await store.restorePages(deleted)
            pages = try await store.pages(of: itemID)
            selectedPageID = deleted.first?.page.id
            session.didChange()
            return true
        } catch {
            presentedError = .saveFailed()
            return false
        }
    }

    // MARK: - Page comments

    func comments(on pageID: PageID) async throws -> [PageObject] {
        guard let store = libraryStore, let page = try await store.page(pageID), page.itemID == itemID,
              let parent = try await store.item(itemID), !parent.isDeleted else { throw StoreError.pageNotFound }
        return try await store.objects(on: pageID).filter { $0.commentText != nil }
    }

    /// Saves new words, or deletes the comment with nil text. A placed note
    /// stays where it is.
    func setComment(on pageID: PageID, replacing expected: PageObject?, text: String?, undoManager: UndoManager?) async throws {
        try await changeComment(on: pageID, undoManager: undoManager) { store in
            try await store.setPageComment(on: pageID, replacing: expected, text: text)
        }
    }

    /// Saves the words with the note pinned to `spot` on the page, or taken
    /// off it with nil: placing a note and moving one, each undone as one.
    func setComment(on pageID: PageID, replacing expected: PageObject?, text: String, spot: CommentSpot?,
                    undoManager: UndoManager?) async throws {
        try await changeComment(on: pageID, undoManager: undoManager) { store in
            try await store.setPageComment(on: pageID, replacing: expected, text: text, spot: spot)
        }
    }

    /// Adds a reply to `comment` (nil `reply`), changes a reply's words, or
    /// deletes it with nil text, each undone as one. Returns the comment as
    /// saved, so an editor open on it carries on from there.
    func setCommentReply(on pageID: PageID, comment expected: PageObject, reply: CommentReply.ID?, text: String?,
                         undoManager: UndoManager?) async throws -> PageObject? {
        var saved: PageObject?
        try await changeComment(on: pageID, undoManager: undoManager) { store in
            let change = try await store.setCommentReply(on: pageID, comment: expected, reply: reply, text: text)
            saved = change.after
            return change
        }
        return saved
    }

    private func changeComment(on pageID: PageID, undoManager: UndoManager?,
                               _ write: (LibraryStore) async throws -> LibraryStore.PageCommentChange) async throws {
        await finishPendingHistory()
        guard let store, let page = try await store.page(pageID), page.itemID == itemID else { throw StoreError.pageNotFound }
        let change = try await write(store)
        registerCommentUndo(change.inverse, undoManager: undoManager)
        await load()
        await loadSelectedPageObjects()
        session.didChange()
    }

    private func registerCommentUndo(_ change: LibraryStore.PageCommentChange, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerCommentUndo(change.inverse, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) {
                    do {
                        guard let store = model.store else { throw StoreError.pageNotFound }
                        _ = try await store.applyPageCommentChange(change)
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.session.didChange()
                        return true
                    } catch {
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.commentHistoryChanged)
                        return false
                    }
                }
            }
        }
        undoManager?.setActionName(L10n.commentAction)
    }

    // MARK: - A PDF's own notes, in a document imported before they were taken in

    /// How many notes this document's file still draws as icons that cannot
    /// be edited: a PDF imported before notes were taken in at import.
    func pdfNotesWaiting() async -> Int {
        guard let store = libraryStore, let pages = try? await store.pages(of: itemID) else { return 0 }
        return await PDFNotesInLibrary.waiting(in: pages, store: store).reduce(0) { $0 + $1.notes.count }
    }

    /// Makes them PaperTack's own notes, each where its icon sat, as a new
    /// import would; undone as one. Returns how many pages took notes in.
    @discardableResult
    func takeInPDFNotes(undoManager: UndoManager?) async throws -> Int {
        await finishPendingHistory()
        guard let store, let parent = try await store.item(itemID), !parent.isDeleted else { throw StoreError.pageNotFound }
        let found = await PDFNotesInLibrary.waiting(in: try await store.pages(of: itemID), store: store)
        let change = try await store.takeInPDFNotes(found, in: itemID)
        guard !change.pages.isEmpty else { return 0 }
        registerPDFNotesUndo(change, reverting: true, undoManager: undoManager)
        historyDidChange()
        await load()
        await loadSelectedPageObjects()
        session.didChange()
        return change.pages.count
    }

    private func registerPDFNotesUndo(_ change: LibraryStore.PDFNotesTakeIn, reverting: Bool, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerPDFNotesUndo(change, reverting: !reverting, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) {
                    do {
                        guard let store = model.store else { throw StoreError.pageNotFound }
                        if reverting {
                            try await store.revertPDFNotesTakeIn(change)
                        } else {
                            try await store.reapplyPDFNotesTakeIn(change)
                        }
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.session.didChange()
                        return true
                    } catch {
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.commentHistoryChanged)
                        return false
                    }
                }
            }
        }
        undoManager?.setActionName(L10n.pdfNotesUndoAction)
    }

    // MARK: - Notebook template pages

    func appendNotebookPage(after expectedID: PageID, undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard !isChangingNotebookPage, let store, item?.kind == .notebook,
              selectedPageID == expectedID, let last = pages.last, last.id == expectedID else { return }
        isChangingNotebookPage = true
        defer { isChangingNotebookPage = pendingHistory > 0 }
        let change = try await store.appendNotebookPage(matching: last)
        registerNotebookPageUndo(NotebookUndoStep(change), undoManager: undoManager)
        selectedPageID = change.page.id
        await load()
        await loadSelectedPageObjects()
        session.didChange()
    }

    func addNotebookPage(_ template: PageTemplate, after anchor: PageID?, undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard !isChangingNotebookPage, let store else { throw StoreError.pageNotFound }
        isChangingNotebookPage = true
        defer { isChangingNotebookPage = pendingHistory > 0 }
        let change = try await store.addNotebookPage(template, to: itemID, after: anchor,
                                                     headings: TemplateHeadings.textBoxes(for: template))
        registerNotebookPageUndo(NotebookUndoStep(change), undoManager: undoManager)
        selectedPageID = change.page.id
        await load()
        await loadSelectedPageObjects()
        session.didChange()
    }

    // MARK: - Saved templates

    /// Saves `pageID`, with what is drawn and typed on it, as a template.
    func saveTemplate(from pageID: PageID, named name: String) async throws {
        await finishPendingHistory()
        guard let store = libraryStore else { throw StoreError.pageNotFound }
        _ = try await store.saveTemplate(from: pageID, named: name)
        savedTemplates = try await store.savedTemplates()
    }

    /// A new page made from a saved template, after `anchor`; undone and
    /// redone like any added page.
    func addNotebookPage(fromTemplate templateID: SavedTemplateID, after anchor: PageID?,
                         undoManager: UndoManager?) async throws {
        await finishPendingHistory()
        guard !isChangingNotebookPage, let store else { throw StoreError.pageNotFound }
        isChangingNotebookPage = true
        defer { isChangingNotebookPage = pendingHistory > 0 }
        let change = try await store.addNotebookPage(fromTemplate: templateID, to: itemID, after: anchor)
        registerNotebookPageUndo(NotebookUndoStep(change), undoManager: undoManager)
        selectedPageID = change.page.id
        await load()
        await loadSelectedPageObjects()
        session.didChange()
    }

    func renameSavedTemplate(_ id: SavedTemplateID, to name: String) async throws {
        guard let store = libraryStore else { throw StoreError.itemNotFound }
        try await store.renameSavedTemplate(id, to: name)
        savedTemplates = try await store.savedTemplates()
    }

    /// Not undoable; the screen asks first. Pages made from it stay.
    func deleteSavedTemplate(_ id: SavedTemplateID) async throws {
        guard let store = libraryStore else { throw StoreError.itemNotFound }
        try await store.deleteSavedTemplate(id)
        savedTemplates = try await store.savedTemplates()
    }

    @MainActor private final class NotebookUndoStep {
        var change: LibraryStore.NotebookPageChange?
        init(_ change: LibraryStore.NotebookPageChange? = nil) { self.change = change }
    }

    private func registerNotebookPageUndo(_ step: NotebookUndoStep, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                // UndoManager routes registration to redo only within this
                // synchronous callback. Native keyboard/menu requests may consume
                // this slot immediately; serialize their mutations until its token
                // is armed by the preceding durable transition.
                let inverse = NotebookUndoStep()
                model.registerNotebookPageUndo(inverse, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) {
                    do {
                        guard let store = model.store, let change = step.change else { throw StoreError.pageNotFound }
                        let result = try await store.toggleNotebookPage(change)
                        inverse.change = result
                        if !result.isDeleted { model.selectedPageID = result.page.id }
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.session.didChange()
                        return true
                    } catch {
                        await model.load()
                        await model.loadSelectedPageObjects()
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.notebookPageChanged)
                        return false
                    }
                }
            }
        }
        undoManager?.setActionName(L10n.addNotebookPage)
    }

    // MARK: - Adding and replacing pages (scan, rescan)

    /// Adds validated pages after the selected page and selects the first.
    func insertPages(_ prepared: DocumentImporter.Prepared) async {
        await finishPendingHistory()
        guard let store else { return }
        do {
            let inserted = try await store.insertPages(prepared.pages, into: itemID, after: selectedPageID, assets: prepared.assets)
            pages = try await store.pages(of: itemID)
            selectedPageID = inserted.first?.id ?? selectedPageID
            session.didChange()
        } catch {
            presentedError = .saveFailed()
        }
    }

    /// Rescan/replace: the selected page keeps its place and identity and
    /// shows the first new page; further new pages go right after it. The
    /// chosen look (filter, brightness, contrast) carries over; crop and
    /// rotation described the old capture, so they reset.
    func replaceSelectedPage(with prepared: DocumentImporter.Prepared, undoManager: UndoManager?) async {
        await finishPendingHistory()
        guard let store, let page = selectedPage, let first = prepared.pages.first else { return }
        let look = page.transform
        let replacement = LibraryStore.PageContentSnapshot(
            sourceSize: first.sourceSize, content: first.content,
            transform: PageTransform(filter: look.filter, brightness: look.brightness, contrast: look.contrast))
        do {
            let change = try await store.replacePage(page.id, with: replacement, inserting: Array(prepared.pages.dropFirst()),
                                                     assets: prepared.assets)
            registerReplacementUndo(change, undoManager: undoManager)
            pages = try await store.pages(of: itemID)
            selectedPageID = page.id
            session.didChange()
        } catch {
            presentedError = .saveFailed()
        }
    }

    private func registerReplacementUndo(_ change: LibraryStore.PageReplacement, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerReplacementRedo(change, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) { await model.commitReplacement(change, undoing: true) }
            }
        }
        undoManager?.setActionName(L10n.undoReplacePage)
    }

    private func registerReplacementRedo(_ change: LibraryStore.PageReplacement, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerReplacementUndo(change, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) { await model.commitReplacement(change, undoing: false) }
            }
        }
        undoManager?.setActionName(L10n.undoReplacePage)
    }

    private func commitReplacement(_ change: LibraryStore.PageReplacement, undoing: Bool) async -> Bool {
        guard let store else { return false }
        do {
            if undoing {
                try await store.revertPageReplacement(change)
            } else {
                try await store.reapplyPageReplacement(change)
            }
            pages = try await store.pages(of: itemID)
            selectedPageID = change.pageID
            session.didChange()
            return true
        } catch {
            presentedError = .saveFailed()
            return false
        }
    }

    // MARK: - Correcting recognized text

    /// What a page's recognized text is now, as the OCR panel says it.
    enum RecognitionState: Equatable {
        /// Never read, or read from paper the page no longer shows.
        case none
        case failed
        /// A digital page's own text, which find and selection use instead of
        /// anything recognized — so a correction would not show there.
        case ownText
        /// Read, and current. `correctedAt` says whether someone corrected it.
        case recognized(PageRecognition)
    }

    func recognitionState(of pageID: PageID) async -> RecognitionState {
        guard let store = libraryStore, let page = pages.first(where: { $0.id == pageID }) else { return .none }
        if let own = try? await store.embeddedText(for: pageID), !own.isEmpty { return .ownText }
        guard let result = try? await store.recognition(for: pageID), result.sourceRevision == page.revision else {
            return .none
        }
        switch result.status {
        case .completed: return .recognized(result)
        case .failed: return .failed
        case .pending: return .none
        }
    }

    /// How many of these pages hold text someone corrected, which recognizing
    /// them again would replace.
    func correctedPageCount(among pageIDs: Set<PageID>) async -> Int {
        var count = 0
        for id in pageIDs {
            if case .recognized(let result) = await recognitionState(of: id), result.correctedAt != nil { count += 1 }
        }
        return count
    }

    /// Saves corrected lines for a page. False when nothing changed, so there
    /// is nothing to save or undo. Throws `StoreError.recognitionChanged`
    /// when the page was recognized again, or got new paper, while the
    /// editor was open; the editor says so rather than overwrite it.
    @discardableResult
    func correctRecognition(on pageID: PageID, expected: PageRecognition, texts: [String],
                            undoManager: UndoManager?) async throws -> Bool {
        await finishPendingHistory()
        guard let store, let page = try await store.page(pageID), page.itemID == itemID else {
            throw StoreError.pageNotFound
        }
        guard let change = try await store.correctRecognition(on: pageID, expected: expected, texts: texts) else {
            return false
        }
        registerRecognitionUndo(change.inverse, undoManager: undoManager)
        await load()
        session.didChange()
        return true
    }

    private func registerRecognitionUndo(_ change: LibraryStore.RecognitionCorrection, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerRecognitionUndo(change.inverse, undoManager: undoManager)
                model.enqueueHistory(undoManager: undoManager) {
                    do {
                        guard let store = model.store else { throw StoreError.pageNotFound }
                        try await store.applyRecognitionCorrection(change)
                        model.selectedPageID = change.pageID
                        await model.load()
                        model.session.didChange()
                        return true
                    } catch {
                        await model.load()
                        model.presentedError = PresentedError(title: L10n.genericErrorTitle,
                                                              message: L10n.ocrCorrectionHistoryChanged)
                        return false
                    }
                }
            }
        }
        undoManager?.setActionName(L10n.ocrCorrectionAction)
        // Registered from a Task, which the undo manager's notifications do
        // not cover: without this the Undo buttons go on showing the state
        // from before the correction.
        historyDidChange()
    }

    // MARK: - Redaction

    /// What applying a redaction would do, worked out before anything is
    /// written, for the review.
    struct RedactionReview {
        /// The redacted page exactly as it would be written: the engine's own
        /// drawing, not a preview of it.
        let picture: Data
        /// Marks drawn over the areas, which would show over the black.
        let marks: [PageObject]
        /// Private comments on the page, which stay.
        let comments: Int
        /// Another page still uses this page's original: the redacted content
        /// stays reachable there.
        let originalUsedElsewhere: Bool
        /// iCloud copies already synced are not removed by redacting.
        let syncIsOn: Bool
        /// The page carries words a reader can select: all of them go, not
        /// only those under the areas.
        let hasSelectableText: Bool
    }

    func redactionReview(of page: Page, areas: [NormalizedRect]) async throws -> RedactionReview {
        guard let store, let renderer = session.environment?.renderer else { throw StoreError.pageNotFound }
        let picture = try await PageRedaction.redactedPNG(for: page, rectangles: areas, renderer: renderer)
        let objects = try await store.objects(on: page.id)
        let marks = PageRedactionReview.marksOverlapping(areas, in: objects, sourceSize: page.sourceSize)
        let comments = PageRedactionReview.comments(in: objects).count
        var shared = false
        if let asset = page.content.assetID { shared = try await store.isAssetUsedElsewhere(asset, besides: page.id) }
        return RedactionReview(picture: picture, marks: marks, comments: comments, originalUsedElsewhere: shared,
                               syncIsOn: (try? await store.syncIsEnabled()) ?? false,
                               hasSelectableText: try await renderer.paperHasWords(page))
    }

    /// Redacts a page: its paper flattened with the areas painted black, the
    /// marks given removed, its recognized words and undo history deleted.
    ///
    /// **The document's whole undo history is cleared afterwards**, every
    /// target's: it holds snapshots of ink and text boxes, words included,
    /// and an Undo after a redaction must not bring back a mark it removed.
    func redact(_ page: Page, areas: [NormalizedRect], removingMarks marks: [PageObject],
                undoManager: UndoManager?) async throws -> RedactionOutcome {
        // The screen is opened only for Pro; this keeps any other way in honest.
        try SubscriptionStore.shared.require(.redact)
        await finishPendingHistory()
        guard let store, let renderer = session.environment?.renderer,
              let current = try await store.page(page.id), current.itemID == itemID else { throw StoreError.pageNotFound }
        let outcome = try await PageRedactor(store: store, renderer: renderer)
            .redact(current, rectangles: areas, removingMarks: marks)
        undoManager?.removeAllActions()
        historyDidChange()
        await load()
        await loadSelectedPageObjects()
        session.didChange()
        return outcome
    }

    /// Redacts each page given with its areas, as Find & Redact applies them:
    /// the one-page engine, page by page, the marks over each page's areas
    /// removed when asked. Stops at the first page that fails; the pages
    /// before it stay redacted (there is no undo). The document's whole undo
    /// history is cleared afterwards, as for one page, and also when it stops.
    func redactPages(_ targets: [(Page, [NormalizedRect])], removingMarks: Bool, undoManager: UndoManager?,
                     progress: (Int) -> Void) async throws -> [RedactionOutcome] {
        try SubscriptionStore.shared.require(.redact)
        await finishPendingHistory()
        guard let store, let renderer = session.environment?.renderer else { throw StoreError.pageNotFound }
        var outcomes: [RedactionOutcome] = []
        do {
            for (page, areas) in targets {
                guard let current = try await store.page(page.id), current.itemID == itemID else { throw StoreError.pageNotFound }
                let marks = removingMarks
                    ? PageRedactionReview.marksOverlapping(areas, in: try await store.objects(on: current.id),
                                                           sourceSize: current.sourceSize)
                    : []
                outcomes.append(try await PageRedactor(store: store, renderer: renderer)
                    .redact(current, rectangles: areas, removingMarks: marks))
                progress(outcomes.count)
            }
        } catch {
            if !outcomes.isEmpty { await settleAfterRedaction(undoManager: undoManager) }
            throw error
        }
        await settleAfterRedaction(undoManager: undoManager)
        return outcomes
    }

    private func settleAfterRedaction(undoManager: UndoManager?) async {
        undoManager?.removeAllActions()
        historyDidChange()
        await load()
        await loadSelectedPageObjects()
        session.didChange()
    }

    private func replace(_ page: Page) {
        if let index = pages.firstIndex(where: { $0.id == page.id }) {
            pages[index] = page
        }
    }
}
