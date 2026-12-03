import PaperTackCore
import PaperTackStore
import SwiftUI

/// A single lasso for all editable page content, on every platform.
struct PageSelectionOverlay: View {
    let model: DocumentModel
    let page: Page
    let sourceToView: CGAffineTransform
    let visible: CGRect
    let mode: PageSelectionMode
    let selectAllRequest: Int
    var enablesTwoFingerNavigation = false
    /// The kinds of content a loop may pick up. Anything else on the page is
    /// invisible to the lasso: not selected, not moved, not counted.
    var allowed: Set<LassoContent> = Set(LassoContent.allCases)
    let undoManager: UndoManager?
    @Binding var hiddenIDs: Set<PageObjectID>
    /// Told what the lasso holds whenever that changes, and nothing once the
    /// lasso is put down.
    var selectedIDsChanged: (Set<PageObjectID>) -> Void = { _ in }
    let onOpen: (PageObject) -> Void
    @Environment(\.displayScale) private var displayScale
    /// Night mode turns everything drawn over the page, this overlay included.
    @Environment(\.pageNightMode) private var isNight
    @State private var selectedIDs: Set<PageObjectID> = []
    @State private var selectionContour: PageSelectionContour?
    @State private var points: [CGPoint] = []
    @State private var moving: [PageObject] = []
    @State private var movePage: Page?
    @State private var translation: CGSize = .zero
    @State private var sourceTranslation: CGPoint = .zero
    @State private var isSaving = false
    @State private var preview: CGImage?
    @State private var movingPreview: CGImage?
    /// Handwriting in the selection that is being turned into text.
    @State private var handwriting: HandwritingRequest?
    /// The selection being linked to a page or a web address.
    @State private var linkRequest: MarkLinkRequest?
    /// A resize or turn in progress from one of the selection's handles, with
    /// the exact selection and page it started from.
    @State private var handleDrag: SelectionHandleDrag?
    @State private var handleObjects: [PageObject] = []
    @State private var handlePage: Page?
    /// Shown for a moment after the selection is kept as a sticker.
    @State private var stickerSaved = false
    /// A new flashcard from the selection's words, in the card editor.
    @State private var flashcardRequest: FlashcardEditorRequest?
    /// Saved in the editor, to be said once the editor has closed.
    @State private var flashcardSaved = false
    /// Shown for a moment after that card is saved.
    @State private var flashcardAdded = false
    /// Make Flashcard on a selection of handwriting alone, without Pro.
    @State private var proFeature: ProFeature?

    private var objects: [PageObject] {
        model.selectedPageObjects.filter { object in
            guard object.pageID == page.id, PageSelectionGeometry.bounds(of: object) != nil,
                  let kind = LassoContent.kind(of: object) else { return false }
            return allowed.contains(kind)
        }
    }
    private var selected: [PageObject] { objects.filter { selectedIDs.contains($0.id) } }
    private var previewKey: String { "\(page.id.rawValue):\(page.revision):\(selectedIDs.map(\.rawValue).sorted().joined(separator: ","))" }

    var body: some View {
        lasso
            .sheet(item: $handwriting) { request in
                HandwritingSheet(model: model, request: request, undoManager: undoManager) { clearSelection() }
            }
            .sheet(item: $linkRequest) { request in
                MarkLinkSheet(model: model, request: request, undoManager: undoManager) {}
            }
            // Said once the editor has closed, so the words are seen in full.
            .sheet(item: $flashcardRequest, onDismiss: {
                if flashcardSaved { flashcardSaved = false; flashcardWasAdded() }
            }) { request in
                SelectionFlashcardSheet(model: model, request: request) { flashcardSaved = true }
            }
            .proPaywall($proFeature)
    }

    /// The lasso and what it holds; the sheets it opens are in `body`, so
    /// neither chain of modifiers grows past a dozen.
    private var lasso: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                touchSurface
                    .accessibilityLabel(L10n.inkLasso)
                    .accessibilityValue(L10n.selectionCount(selected.count))
                    .accessibilityIdentifier("page-selection-canvas")
                    .accessibilityAction(named: L10n.selectAll) { selectAll() }
                    .accessibilityAction(named: L10n.deselectAll) { clearSelection() }
                if !hiddenIDs.isEmpty, let movingPreview {
                    Image(decorative: movingPreview, scale: 1).resizable()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .transformEffect(handleDrag?.viewTransform ?? .identity)
                        .offset(translation).allowsHitTesting(false)
                }
                Canvas { context, _ in
                    let live = handleDrag?.viewTransform ?? .identity
                    if selectionContour == nil {
                        for object in selected {
                            guard let bounds = PageSelectionGeometry.bounds(of: object) else { continue }
                            let rect = bounds.applying(sourceToView).offsetBy(dx: translation.width, dy: translation.height)
                            context.stroke(Path(rect).applying(live), with: .color(Theme.accent.opacity(0.45)), lineWidth: 1)
                        }
                    }
                    if let bounds = PageSelectionGeometry.bounds(of: selected) {
                        let outline: Path
                        if let selectionContour {
                            let vertices = selectionContour.viewPoints(selectionBounds: bounds, sourceToView: sourceToView)
                                .map { CGPoint(x: $0.x + translation.width, y: $0.y + translation.height) }
                            outline = closedPath(vertices)
                        } else {
                            let rect = bounds.applying(sourceToView).offsetBy(dx: translation.width, dy: translation.height)
                            outline = Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 3).applying(live)
                        }
                        context.stroke(outline, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    }
                    let outline = PageSelectionGeometry.loop(from: points, mode: mode)
                    if let first = outline.first {
                        var path = Path(); path.move(to: first)
                        for point in outline.dropFirst() { path.addLine(to: point) }
                        path.closeSubpath()
                        context.fill(path, with: .color(Theme.accent.opacity(0.07)))
                        context.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    }
                }
                .accessibilityChildren {
                    ForEach(objects) { object in
                        Button { selectedIDs = [object.id]; selectionContour = nil } label: {
                            Text(objectLabel(object))
                        }
                        .accessibilityValue(objectValue(object))
                        .accessibilityIdentifier(object.payload.kind == "text" ? "inline-text-object" : "selection-object-\(object.id.rawValue)")
                        .accessibilityActions {
                            if object.payload.kind == "text" || object.payload.kind == "image" {
                                Button(L10n.selectionEdit) { onOpen(object) }
                            }
                        }
                    }
                }
                .allowsHitTesting(false)
                if !selected.isEmpty, moving.isEmpty, !isSaving, let bounds = PageSelectionGeometry.bounds(of: selected) {
                    handles(around: bounds.applying(sourceToView))
                }
                if stickerSaved, !visible.isNull, !visible.isEmpty {
                    notice(L10n.stickerSaved, id: "selection-sticker-saved")
                } else if flashcardAdded, !visible.isNull, !visible.isEmpty {
                    notice(L10n.flashcardsAdded, id: "selection-flashcard-added")
                }
                if selected.isEmpty, points.isEmpty, MarkupClipboard.shared.hasContent, !visible.isNull, !visible.isEmpty {
                    pasteButton.nightFilter(isNight)
                        .position(x: visible.midX, y: visible.minY + 34)
                }
                if let frame = toolbarFrame {
                    selectionToolbar
                        // Controls stay as they are at night; the page's filter is
                        // its own opposite, so applying it again here undoes it.
                        .nightFilter(isNight)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            .coordinateSpace(name: SelectionHandle.space)
            .clipped()
            .task(id: previewKey) {
                preview = nil
                guard !selectedIDs.isEmpty, let renderer = model.session.environment?.renderer else { return }
                let key = previewKey
                let scale = min(2, max(0.25, proxy.size.width / page.geometry.pageSize.width * displayScale))
                guard let image = try? await renderer.renderSelection(page, objectIDs: selectedIDs, pixelsPerPoint: scale),
                      !Task.isCancelled, previewKey == key else { return }
                preview = image
            }
        }
        .onChange(of: selectAllRequest) { _, _ in selectAll() }
        .onChange(of: page.id) { _, _ in reset(); clearSelection() }
        .onChange(of: page.geometry) { _, _ in reset(); clearSelection() }
        .onChange(of: mode) { _, _ in reset(); clearSelection() }
        // Narrowing what the lasso may hold lets go of anything it no longer may.
        .onChange(of: allowed) { _, _ in reset(); clearSelection() }
        .onChange(of: selectedIDs) { _, ids in selectedIDsChanged(ids) }
        .onDisappear { hiddenIDs = []; selectedIDsChanged([]) }
    }

    private func closedPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }

    private func clearSelection() {
        selectedIDs = []; selectionContour = nil
    }

    private func objectLabel(_ object: PageObject) -> String {
        switch object.payload {
        case .text: L10n.textBox
        case .image: L10n.markupImage
        case .ink, .comment: L10n.markup
        }
    }

    private func objectValue(_ object: PageObject) -> String {
        if case .text(let box) = object.payload { return box.text }
        return selectedIDs.contains(object.id) ? L10n.selectionOn : L10n.selectionOff
    }

    /// Said for a moment at the top of the page: a sticker kept, a card added.
    private func notice(_ text: String, id: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.app(.subheadline).weight(.medium))
            .padding(.horizontal, Theme.Space.md).padding(.vertical, Theme.Space.xs)
            .background(Theme.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(Theme.separator) }
            .shadow(color: Theme.paperShadow, radius: 5, y: 3)
            .nightFilter(isNight)
            .position(x: visible.midX, y: SelectionNotice.centerY(visible: visible, toolbar: toolbarFrame))
            // It can sit over the selection (below the bar): a drag, a
            // double tap or a handle under it still reaches the lasso.
            .allowsHitTesting(false)
            .accessibilityIdentifier(id)
    }

    /// Where the selection bar shows, or nil when it does not.
    private var toolbarFrame: CGRect? {
        guard !selected.isEmpty, moving.isEmpty, handleDrag == nil, !visible.isNull, !visible.isEmpty,
              let bounds = PageSelectionGeometry.bounds(of: selected) else { return nil }
        return InlineTextLayout.toolbarFrame(box: bounds.applying(sourceToView), visible: visible,
                                             size: CGSize(width: 300, height: 52))
    }

    private var selectionToolbar: some View {
        HStack(spacing: 4) {
            Text(L10n.selectionCount(selected.count)).font(.app(.caption)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.leading, 12)
            Spacer(minLength: 0)
            if selected.count == 1, let object = selected.first {
                switch object.payload {
                case .text, .image:
                    Button { onOpen(object) } label: { Image(systemName: "pencil").frame(width: 44, height: 44) }
                        .accessibilityLabel(L10n.selectionEdit).accessibilityIdentifier("selection-edit")
                default: EmptyView()
                }
            }
            Button { deleteSelection() } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                .accessibilityLabel(L10n.selectionDelete).accessibilityIdentifier("selection-delete")
            Menu {
                // Offered only for pen ink: highlighter marks, text and images
                // are not handwriting, and stay as they are.
                if !DocumentModel.handwriting(in: selected).isEmpty {
                    Button { handwriting = HandwritingRequest(objects: selected) } label: {
                        Label(L10n.handwritingConvert, systemImage: "character.cursor.ibeam")
                    }
                    .accessibilityIdentifier("selection-convert-text")
                }
                // Typed words or pen ink to put on a card's front.
                if SelectionFlashcard.canMake(from: selected) {
                    Button { makeFlashcard() } label: {
                        Label(L10n.flashcardsMakeFromSelection, systemImage: "rectangle.on.rectangle.angled")
                    }
                    .accessibilityIdentifier("selection-make-flashcard")
                }
                editingItems
                Divider()
                linkItems
                Divider()
                Button(L10n.selectAll) { selectAll() }.accessibilityIdentifier("selection-all")
                Button(L10n.inlineMoveLeft) { nudge(-10, 0) }.accessibilityIdentifier("selection-left")
                Button(L10n.inlineMoveRight) { nudge(10, 0) }.accessibilityIdentifier("selection-right")
                Button(L10n.inlineMoveUp) { nudge(0, -10) }.accessibilityIdentifier("selection-up")
                Button(L10n.inlineMoveDown) { nudge(0, 10) }.accessibilityIdentifier("selection-down")
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel(L10n.more).accessibilityIdentifier("selection-more")
            Button { clearSelection() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel(L10n.deselectAll).accessibilityIdentifier("selection-clear")
        }
        .buttonStyle(.plain).font(.system(size: 18)).foregroundStyle(Theme.primaryText)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.separator) }
        .shadow(color: Theme.paperShadow, radius: 5, y: 3)
        .accessibilityElement(children: .contain).accessibilityIdentifier("selection-toolbar")
        .disabled(isSaving)
    }

    @ViewBuilder private var touchSurface: some View {
        #if os(iOS)
        Group {
            NotebookLassoTouchSurface(changed: changeLasso, ended: endLasso, cancelled: reset, opened: openObject)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #else
        legacyTouchSurface
        #endif
    }

    private var legacyTouchSurface: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { PageGestures.moved(); changeLasso($0.startLocation, $0.location, $0.translation) }
                .onEnded { endLasso($0.location, $0.translation) })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { openObject($0.location) })
    }

    private func openObject(_ point: CGPoint) {
        guard !isSaving, let object = PageSelectionGeometry.hit(at: point, objects: objects, sourceToView: sourceToView) else { return }
        switch object.payload { case .text, .image: onOpen(object); default: break }
    }

    private func changeLasso(_ start: CGPoint, _ location: CGPoint, _ translation: CGSize) {
        guard !isSaving else { return }
        if points.isEmpty && moving.isEmpty {
            if startsOnSelection(start) {
                moving = selected; movePage = page
                movingPreview = preview
            } else { points = [start] }
        }
        if !moving.isEmpty { setTranslation(translation) }
        else if points.last.map({ hypot($0.x - location.x, $0.y - location.y) > 1 }) ?? true {
            points.append(location)
        }
    }

    private func endLasso(_ location: CGPoint, _ delta: CGSize) {
        guard !isSaving else { return }
        if !moving.isEmpty {
            setTranslation(delta)
            if abs(translation.width) > 1 || abs(translation.height) > 1 { commitMove() }
            else { reset() }
        } else {
            points.append(location)
            let result = PageSelectionGeometry.selection(from: points, mode: mode, objects: objects, sourceToView: sourceToView)
            selectedIDs = Set(result.map(\.id))
            if mode == .freehand, points.count >= 3, let first = points.first,
               points.contains(where: { hypot($0.x - first.x, $0.y - first.y) > 3 }),
               let bounds = PageSelectionGeometry.bounds(of: result) {
                selectionContour = PageSelectionContour(viewPoints: points, selectionBounds: bounds, sourceToView: sourceToView)
            } else { selectionContour = nil }
            points = []
        }
    }


    private func startsOnSelection(_ point: CGPoint) -> Bool {
        guard let bounds = PageSelectionGeometry.bounds(of: selected) else { return false }
        if let selectionContour {
            return selectionContour.contains(point, selectionBounds: bounds, sourceToView: sourceToView)
        }
        return bounds.applying(sourceToView).insetBy(dx: -6, dy: -6).contains(point)
    }

    private func selectAll() {
        guard !isSaving else { return }
        selectedIDs = Set(objects.filter { PageSelectionGeometry.bounds(of: $0)?.intersects(page.geometry.cropRect) ?? false }.map(\.id))
        selectionContour = nil
    }

    private func setTranslation(_ value: CGSize) {
        guard let bounds = PageSelectionGeometry.bounds(of: moving), let movePage else { return }
        sourceTranslation = PageSelectionGeometry.dragTranslation(of: bounds, by: value,
            sourceToView: sourceToView, crop: movePage.geometry.cropRect)
        translation = PageSelectionGeometry.viewDelta(sourceTranslation, sourceToView: sourceToView)
        hiddenIDs = movingPreview != nil && translation != .zero ? Set(moving.map(\.id)) : []
    }

    private func nudge(_ x: CGFloat, _ y: CGFloat) {
        guard !isSaving else { return }
        moving = selected; movePage = page
        movingPreview = preview
        setTranslation(CGSize(width: x, height: y)); commitMove()
    }

    private func commitMove() {
        guard let snapshot = movePage else { reset(); return }
        let expected = moving, delta = sourceTranslation
        isSaving = true
        Task {
            do { try await model.moveSelection(expected, on: snapshot, by: delta, undoManager: undoManager) }
            catch StoreError.pageObjectsChanged {
                model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.markupChanged)
            } catch { model.presentedError = .saveFailed() }
            reset(); isSaving = false
        }
    }

    private func reset() {
        points = []; moving = []; movingPreview = nil; movePage = nil; translation = .zero; sourceTranslation = .zero; hiddenIDs = []
        handleDrag = nil; handleObjects = []; handlePage = nil
    }

    // MARK: - Lasso editing

    /// Cut, copy, duplicate, paste, colour, size and turn — the ⋯ menu's
    /// editing half. Turning is offered only for ink: a text box or an image
    /// stores no angle.
    @ViewBuilder private var editingItems: some View {
        Button { cutSelection() } label: { Label(L10n.selectionCut, systemImage: "scissors") }
            .accessibilityIdentifier("selection-cut")
        Button { copySelection() } label: { Label(L10n.selectionCopy, systemImage: "doc.on.doc") }
            .accessibilityIdentifier("selection-copy")
        Button { duplicateSelection() } label: { Label(L10n.selectionDuplicate, systemImage: "plus.square.on.square") }
            .accessibilityIdentifier("selection-duplicate")
        Button { saveAsSticker() } label: { Label(L10n.stickerSave, systemImage: "star.square.on.square") }
            .accessibilityIdentifier("selection-save-sticker")
        if MarkupClipboard.shared.hasContent {
            Button { paste() } label: { Label(L10n.selectionPaste, systemImage: "doc.on.clipboard") }
                .accessibilityIdentifier("selection-paste")
        }
        if selected.contains(where: { if case .ink = $0.payload { true } else { false } }) {
            Menu {
                ForEach(PaletteSwatch.pen) { swatch in
                    Button(swatch.name) { recolor(swatch.color) }
                        .accessibilityIdentifier("selection-color-\(swatch.id)")
                }
            } label: { Label(L10n.markupColor, systemImage: "paintpalette") }
                .accessibilityIdentifier("selection-color")
        }
        Divider()
        Button { scaleFromMenu(1.25) } label: { Label(L10n.selectionLarger, systemImage: "plus.magnifyingglass") }
            .accessibilityIdentifier("selection-larger")
        Button { scaleFromMenu(0.8) } label: { Label(L10n.selectionSmaller, systemImage: "minus.magnifyingglass") }
            .accessibilityIdentifier("selection-smaller")
        if DocumentModel.canRotate(selected) {
            Button { rotate(by: -.pi / 2) } label: { Label(L10n.rotateLeft, systemImage: "rotate.left") }
                .accessibilityIdentifier("selection-rotate-left")
            Button { rotate(by: .pi / 2) } label: { Label(L10n.rotateRight, systemImage: "rotate.right") }
                .accessibilityIdentifier("selection-rotate-right")
        }
    }

    /// Link to Page… or a web address, and Remove Link once there is one.
    @ViewBuilder private var linkItems: some View {
        let linked = selected.contains { $0.link != nil }
        Button { linkRequest = MarkLinkRequest(objects: selected, page: page) } label: {
            Label(linked ? L10n.markLinkEdit : L10n.markLinkAdd, systemImage: "link")
        }
        .accessibilityIdentifier("selection-link")
        if linked {
            Button(role: .destructive) { removeLink() } label: {
                Label(L10n.markLinkRemove, systemImage: "minus.circle")
            }
            .accessibilityIdentifier("selection-link-remove")
        }
    }

    private func removeLink() {
        let expected = selected, snapshot = page
        guard !expected.isEmpty else { return }
        perform { try await model.linkSelection(expected, to: nil, on: snapshot, undoManager: undoManager) }
    }

    /// Paste, while the lasso holds nothing and something has been copied.
    private var pasteButton: some View {
        Button { paste() } label: {
            Label(L10n.selectionPaste, systemImage: "doc.on.clipboard")
                .font(.app(.subheadline).weight(.medium)).padding(.horizontal, 14).frame(minHeight: 44)
        }
        .buttonStyle(.plain).foregroundStyle(Theme.primaryText)
        .background(Theme.surface, in: Capsule())
        .overlay { Capsule().strokeBorder(Theme.separator) }
        .shadow(color: Theme.paperShadow, radius: 5, y: 3)
        .accessibilityIdentifier("lasso-paste")
        .disabled(isSaving)
    }

    /// The corner handle that resizes and, for ink, the handle that turns.
    /// The turn handle goes on the side of the selection the selection bar is
    /// not on — the bar sits just above a selection when there is room, and
    /// would cover it — or at the left edge when that side is out of view.
    @ViewBuilder private func handles(around rect: CGRect) -> some View {
        // A held handle rides with the preview, so it stays under the finger.
        let live = handleDrag?.viewTransform ?? .identity
        let corner = CGPoint(x: rect.maxX, y: rect.maxY).applying(live)
        SelectionHandle(symbol: "arrow.up.left.and.arrow.down.right", label: L10n.selectionResizeHandle,
                        identifier: "selection-resize-handle",
                        changed: { start, location in dragHandle(.resize, start: start, location: location) },
                        ended: endHandle, increase: { scaleFromMenu(1.25) }, decrease: { scaleFromMenu(0.8) })
            .position(corner)
            .opacity(handleDrag?.kind == .rotate ? 0 : 1)
        if DocumentModel.canRotate(selected) {
            let knob = turnHandlePosition(around: rect).applying(live)
            SelectionHandle(symbol: "arrow.clockwise", label: L10n.selectionRotateHandle,
                            identifier: "selection-rotate-handle",
                            changed: { start, location in dragHandle(.rotate, start: start, location: location) },
                            ended: endHandle, increase: { rotate(by: .pi / 2) }, decrease: { rotate(by: -.pi / 2) })
                .position(knob)
                .opacity(handleDrag?.kind == .resize ? 0 : 1)
        }
    }

    private func turnHandlePosition(around rect: CGRect) -> CGPoint {
        let bar = InlineTextLayout.toolbarFrame(box: rect, visible: visible, size: CGSize(width: 300, height: 52))
        // Clear of the resize handle at the lower right, even on a selection
        // narrower than the two handles side by side.
        let x = min(rect.midX, rect.maxX - 46)
        let below = CGPoint(x: x, y: rect.maxY + 30), above = CGPoint(x: x, y: rect.minY - 30)
        let beside = CGPoint(x: rect.minX - 30, y: rect.midY)
        if bar.midY < rect.midY { return below.y + 22 <= visible.maxY ? below : beside }
        return above.y - 22 >= visible.minY ? above : beside
    }

    /// From the page as the reader sees it to the overlay's own space.
    private var pageToView: CGAffineTransform { page.geometry.pageToSource.concatenating(sourceToView) }

    private func dragHandle(_ kind: SelectionHandleDrag.Kind, start: CGPoint, location: CGPoint) {
        guard !isSaving else { return }
        if handleDrag == nil {
            guard let bounds = SelectionEdits.pageBounds(of: selected, in: page.geometry) else { return }
            let pageAnchor = kind == .resize ? bounds.origin : CGPoint(x: bounds.midX, y: bounds.midY)
            handleDrag = SelectionHandleDrag(kind: kind, anchor: pageAnchor.applying(pageToView), start: start)
            handleObjects = selected; handlePage = page
            selectionContour = nil
            movingPreview = preview
        }
        guard var drag = handleDrag, let snapshot = handlePage else { return }
        switch kind {
        case .resize:
            guard let bounds = SelectionEdits.pageBounds(of: handleObjects, in: snapshot.geometry) else { return }
            let raw = SelectionHandleDrag.scale(anchor: drag.anchor, start: drag.start, current: location)
            drag.scale = SelectionEdits.clampedScale(raw, bounds: bounds, anchor: bounds.origin,
                                                     page: CGRect(origin: .zero, size: snapshot.geometry.pageSize))
        case .rotate:
            drag.angle = SelectionHandleDrag.angle(anchor: drag.anchor, start: drag.start, current: location)
        }
        handleDrag = drag
        hiddenIDs = movingPreview != nil ? Set(handleObjects.map(\.id)) : []
    }

    private func endHandle() {
        guard let drag = handleDrag, let snapshot = handlePage else { reset(); return }
        let expected = handleObjects
        switch drag.kind {
        case .resize:
            guard abs(drag.scale - 1) > 0.005,
                  let bounds = SelectionEdits.pageBounds(of: expected, in: snapshot.geometry) else { reset(); return }
            perform { try await model.scaleSelection(expected, on: snapshot, by: drag.scale, about: bounds.origin,
                                                     undoManager: undoManager) }
        case .rotate:
            guard abs(drag.angle) > 0.005 else { reset(); return }
            perform { try await model.rotateSelection(expected, on: snapshot, by: drag.angle, undoManager: undoManager) }
        }
    }

    private func scaleFromMenu(_ factor: Double) {
        let expected = selected, snapshot = page
        guard let bounds = SelectionEdits.pageBounds(of: expected, in: snapshot.geometry) else { return }
        perform { try await model.scaleSelection(expected, on: snapshot, by: factor,
                                                 about: CGPoint(x: bounds.midX, y: bounds.midY), undoManager: undoManager) }
    }

    private func rotate(by radians: Double) {
        let expected = selected, snapshot = page
        guard DocumentModel.canRotate(expected) else { return }
        perform { try await model.rotateSelection(expected, on: snapshot, by: radians, undoManager: undoManager) }
    }

    private func deleteSelection() {
        let expected = selected, snapshot = page
        guard !expected.isEmpty else { return }
        perform {
            try await model.deleteSelection(expected, on: snapshot, undoManager: undoManager)
            clearSelection()
        }
    }

    private func cutSelection() {
        let expected = selected, snapshot = page
        guard !expected.isEmpty else { return }
        perform {
            try await model.cutSelection(expected, on: snapshot, undoManager: undoManager)
            clearSelection()
        }
    }

    private func copySelection() {
        model.copySelection(selected, on: page)
    }

    private func duplicateSelection() {
        let expected = selected, snapshot = page
        guard !expected.isEmpty else { return }
        perform {
            let copies = try await model.duplicateSelection(expected, on: snapshot, undoManager: undoManager)
            selectedIDs = Set(copies.map(\.id)); selectionContour = nil
        }
    }

    /// Make Flashcard: the card editor with the selection's words on the
    /// front, handwriting read on this device when Pro allows, and anything
    /// drawn as a picture; the selection and the page stay as they are.
    /// Handwriting alone without Pro and no picture of it (it could not be
    /// drawn) shows the paywall instead, as Convert to Text does.
    private func makeFlashcard() {
        let objects = selected, ids = selectedIDs, snapshot = page
        guard !isSaving else { return }
        let canRead = SubscriptionStore.shared.allows(.textRecognition)
        isSaving = true
        Task {
            let picture = SelectionFlashcard.wantsPicture(objects)
                ? try? await model.flashcardPicture(of: ids, on: snapshot) : nil
            isSaving = false
            guard let request = SelectionFlashcard.request(for: objects, canRead: canRead, picture: picture, read: { [model] in
                await SelectionFlashcard.read(objects, model: model)
            }) else {
                proFeature = .textRecognition
                return
            }
            flashcardRequest = request
        }
    }

    private func flashcardWasAdded() {
        Task {
            flashcardAdded = true
            AccessibilityNotification.Announcement(L10n.flashcardsAdded).post()
            try? await Task.sleep(for: .seconds(2.5))
            flashcardAdded = false
        }
    }

    /// Keeps the selection as one of your own stickers, for the Stickers
    /// panel; the selection stays as it is.
    private func saveAsSticker() {
        let ids = selectedIDs, snapshot = page
        guard !ids.isEmpty, !isSaving else { return }
        isSaving = true
        Task {
            do {
                let kept = try await model.saveSelectionAsSticker(ids, on: snapshot)
                isSaving = false
                guard kept != nil else { return }
                stickerSaved = true
                AccessibilityNotification.Announcement(L10n.stickerSaved).post()
                try? await Task.sleep(for: .seconds(2.5))
                stickerSaved = false
            } catch {
                isSaving = false
                model.presentedError = .saveFailed()
            }
        }
    }

    private func paste() {
        let snapshot = page
        perform {
            let copies = try await model.paste(on: snapshot, undoManager: undoManager)
            if !copies.isEmpty { selectedIDs = Set(copies.map(\.id)); selectionContour = nil }
        }
    }

    private func recolor(_ color: RGBAColor) {
        let expected = selected, snapshot = page
        perform { try await model.recolorSelection(expected, to: color, on: snapshot, undoManager: undoManager) }
    }

    /// Runs one lasso edit at a time, reporting a refusal the way a move does.
    private func perform(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isSaving else { return }
        isSaving = true
        Task {
            do { try await work() }
            catch StoreError.pageObjectsChanged {
                model.presentedError = PresentedError(title: L10n.genericErrorTitle, message: L10n.markupChanged)
            } catch { model.presentedError = .saveFailed() }
            reset(); isSaving = false
        }
    }
}

/// Where a notice over the page goes ("Added to Flashcards", a sticker
/// kept). At the top of what shows, unless the selection bar is there, as it
/// is when the selection is near the top: then just above the bar if that
/// fits, else just below it. Seen on an iPhone (2026-12-02): at the top, the
/// bar hid the notice behind it.
enum SelectionNotice {
    static let height: CGFloat = 36

    nonisolated static func centerY(visible: CGRect, toolbar: CGRect?) -> CGFloat {
        let top = visible.minY + 34
        guard let toolbar,
              top + height / 2 + 4 > toolbar.minY, top - height / 2 - 4 < toolbar.maxY else { return top }
        let above = toolbar.minY - 6 - height / 2
        return above - height / 2 >= visible.minY ? above : toolbar.maxY + 6 + height / 2
    }
}
