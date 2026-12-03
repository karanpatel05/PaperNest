import PaperTackCore
import PaperTackStore
import SwiftUI

/// A note waiting for a tap on its page, which says where it goes.
struct NotePlacement: Equatable {
    let pageID: PageID
    /// The saved comment being put on the page or moved, keeping its words;
    /// nil for a new note, written once its spot is chosen.
    let comment: PageObject?

    static func newNote(on pageID: PageID) -> NotePlacement {
        NotePlacement(pageID: pageID, comment: nil)
    }
}

extension DocumentModel {
    /// Pins a saved comment to `spot` with `text` as its words, as one
    /// undoable change: a drag that moved its note, or a tap that placed it.
    /// A failure is shown, and the note stays where it was.
    func pinComment(_ comment: PageObject, text: String, at spot: CommentSpot, undoManager: UndoManager?) async -> Bool {
        do {
            try await setComment(on: comment.pageID, replacing: comment, text: text, spot: spot, undoManager: undoManager)
            return true
        } catch {
            let message = switch error {
            case StoreError.pageObjectsChanged: L10n.placedNoteChanged
            case StoreError.pageNotFound: L10n.commentPageUnavailable
            default: L10n.saveFailed
            }
            presentedError = PresentedError(title: L10n.genericErrorTitle, message: message)
            return false
        }
    }

    /// Where a tap ends a placement: a saved comment goes there at once; a
    /// new note is returned as a draft at that spot, for the editor, and
    /// nothing is saved until its words are. Nil when no note waits for this
    /// page.
    func finishPlacement(on pageID: PageID, at spot: CommentSpot, undoManager: UndoManager?) async -> PageCommentDraft? {
        guard let placement = notePlacement, placement.pageID == pageID else { return nil }
        notePlacement = nil
        guard let comment = placement.comment else {
            return PageCommentDraft(model: self, pageID: pageID, original: nil, undoManager: undoManager, spot: spot)
        }
        if let text = comment.commentText { _ = await pinComment(comment, text: text, at: spot, undoManager: undoManager) }
        return nil
    }
}

/// Comments pinned to a spot, shown as notes on the current page. A tap opens
/// one; a drag moves it. While a note waits for its spot, the whole page
/// takes the next tap instead of the tool in hand.
///
/// Everywhere else the page belongs to the tool under this layer, so writing
/// beside a note is writing.
struct PlacedNotesOverlay: View {
    let model: DocumentModel
    let page: Page
    /// Page space as shown (y down) to this view's space.
    let pageToView: CGAffineTransform
    let undoManager: UndoManager?
    /// Read Only (`DocumentModel.isReadOnly`): a note opens to be read and
    /// stays where it is.
    var readOnly = false

    /// Night mode turns everything over the page; the notes stay as they are.
    @Environment(\.pageNightMode) private var isNight
    @State private var draft: PageCommentDraft?
    @State private var drag: Drag?

    /// A note under a finger, drawn at `center` (this view's space) until the
    /// drop is saved and the page reloads.
    private struct Drag: Equatable {
        let id: PageObjectID
        var center: CGPoint
        var saving = false
    }

    /// The note's drawn size, as written into an exported PDF, and the area
    /// that takes a touch.
    static let side: CGFloat = 24
    static let target: CGFloat = 44
    /// A drag is measured here, not on the note it moves: measured on the
    /// note, each step moves the ruler too and the note falls behind the
    /// finger (seen in the UI test, about half the way).
    private static let space = "placed-notes"

    private var notes: [PageObject] {
        model.selectedPageObjects.filter { $0.pageID == page.id && $0.commentSpot != nil }
    }

    private var isPlacingHere: Bool { model.notePlacement?.pageID == page.id }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(notes) { note in
                    icon(for: note, in: proxy.size)
                }
                if isPlacingHere { placingTarget(proxy.size) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .coordinateSpace(.named(Self.space))
        }
        .sheet(item: $draft) { draft in
            CommentEditorSheet(draft: draft, isReadOnly: readOnly)
        }
        // Move in the note's editor hands the page the next tap: the editor
        // goes, closed here and only here.
        .onChange(of: isPlacingHere) { _, placing in
            if placing { draft = nil }
        }
    }

    /// Where a note is drawn, held so the whole icon stays on the page, as in
    /// an exported PDF.
    static func center(of spot: CommentSpot, geometry: PageGeometry, pageToView: CGAffineTransform, in size: CGSize) -> CGPoint {
        held(spot.pagePoint(in: geometry).applying(pageToView), in: size)
    }

    static func held(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let inset = side / 2
        return CGPoint(x: min(max(point.x, inset), max(size.width - inset, inset)),
                       y: min(max(point.y, inset), max(size.height - inset, inset)))
    }

    /// The spot under a point of this view.
    static func spot(at point: CGPoint, geometry: PageGeometry, pageToView: CGAffineTransform) -> CommentSpot {
        CommentSpot.at(pagePoint: point.applying(pageToView.inverted()), in: geometry)
    }

    private func icon(for note: PageObject, in size: CGSize) -> some View {
        let text = note.commentText ?? ""
        let stored = note.commentSpot.map { Self.center(of: $0, geometry: page.geometry, pageToView: pageToView, in: size) } ?? .zero
        let shown = drag?.id == note.id ? drag?.center ?? stored : stored
        return Image(systemName: "text.bubble.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: Self.side, height: Self.side)
            .background(EditorChrome.purple, in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 1.5) }
            .shadow(color: Theme.paperShadow, radius: 2, y: 1)
            .scaleEffect(drag?.id == note.id && drag?.saving == false ? 1.15 : 1)
            .frame(width: Self.target, height: Self.target)
            .contentShape(Rectangle())
            .onTapGesture { open(note) }
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    PageGestures.moved()
                    guard drag?.saving != true else { return }
                    let moved = CGPoint(x: stored.x + value.translation.width, y: stored.y + value.translation.height)
                    drag = Drag(id: note.id, center: Self.held(moved, in: size))
                }
                .onEnded { value in
                    guard drag?.saving != true else { return }
                    let moved = CGPoint(x: stored.x + value.translation.width, y: stored.y + value.translation.height)
                    drop(note, at: Self.held(moved, in: size))
                }, including: readOnly ? .subviews : .all)
            .nightFilter(isNight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.placedNoteLabel(text))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(note) }
            .accessibilityIdentifier("placed-note")
            .help(text)
            .position(shown)
    }

    private func placingTarget(_ size: CGSize) -> some View {
        Rectangle()
            .fill(Theme.accent.opacity(0.06))
            .overlay { Rectangle().strokeBorder(Theme.accent, lineWidth: 2) }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { place(at: $0) }
            .nightFilter(isNight)
            .accessibilityElement()
            .accessibilityLabel(L10n.placedNoteTarget)
            .accessibilityHint(L10n.placedNoteTargetHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { place(at: CGPoint(x: size.width / 2, y: size.height / 2)) }
            .accessibilityIdentifier("placed-note-target")
    }

    private func open(_ note: PageObject) {
        guard drag == nil, !isPlacingHere else { return }
        draft = PageCommentDraft(model: model, pageID: page.id, original: note, undoManager: undoManager)
    }

    private func drop(_ note: PageObject, at center: CGPoint) {
        guard let text = note.commentText else { drag = nil; return }
        drag = Drag(id: note.id, center: center, saving: true)
        let spot = Self.spot(at: center, geometry: page.geometry, pageToView: pageToView)
        Task {
            if spot != note.commentSpot { _ = await model.pinComment(note, text: text, at: spot, undoManager: undoManager) }
            drag = nil
        }
    }

    private func place(at point: CGPoint) {
        let spot = Self.spot(at: point, geometry: page.geometry, pageToView: pageToView)
        Task {
            if let opened = await model.finishPlacement(on: page.id, at: spot, undoManager: undoManager) { draft = opened }
        }
    }
}

/// Under the toolbar while a note waits for its spot: what to do, and a way
/// out. Turning to another page ends the wait, since the note belongs to the
/// page it was asked for on.
struct NotePlacementBar: View {
    let model: DocumentModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.tap")
                .foregroundStyle(EditorChrome.purple)
                .accessibilityHidden(true)
            Text(L10n.placedNoteHint)
                .font(.app(.subheadline))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            // No Esc shortcut: the find bar, the tool panels and the
            // utilities column already answer Esc and can be up meanwhile.
            Button(L10n.cancel) { model.notePlacement = nil }
                .frame(minHeight: 44)
                .accessibilityIdentifier("placed-note-cancel")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("placed-note-bar")
        .onChange(of: model.selectedPageID) { _, id in
            if id != model.notePlacement?.pageID { model.notePlacement = nil }
        }
    }
}
