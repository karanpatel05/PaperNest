import PaperNestCore
import PaperNestStore
import SwiftUI

/// Filling a form printed flat, as Acrobat's Fill & Sign does: the page's
/// blanks are found (`PageRenderer.detectFormFields`) and outlined, a tap on
/// a line opens a text box sized to it, and a tap on a box ticks it. What is
/// typed is ordinary text boxes; the blanks themselves are never stored.
///
/// Above the inline text editor, so a tap on the next blank both finishes the
/// words being typed and starts the next; the blank being typed in, and any
/// already filled, have no outline, so taps there reach the words.
struct FieldFillOverlay: View {
    let model: DocumentModel
    let page: Page
    let sourceToView: CGAffineTransform
    let visible: CGRect
    let session: InlineTextSession
    let zoom: CGFloat
    let undoManager: UndoManager?
    let done: () -> Void

    @State private var found: [DetectedFormField]?
    @State private var foundFor: PageID?
    @State private var failed = false
    @State private var isPlacing = false
    @Environment(\.pageNightMode) private var isNight

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(open) { field in fieldButton(field) }
            if !visible.isNull, !visible.isEmpty {
                bar.nightFilter(isNight)
                    .position(x: visible.midX, y: visible.minY + 34)
            }
        }
        .task(id: "\(page.id.rawValue)-\(page.revision)") { await detect() }
    }

    /// The blanks still to fill: not under a text box, and not the one being typed in.
    private var open: [DetectedFormField] {
        guard let found, foundFor == page.id else { return [] }
        let typed: [CGRect] = model.selectedPageObjects.compactMap { object in
            guard object.pageID == page.id, case .text(let box) = object.payload else { return nil }
            return box.frame
        }
        let editing = session.page?.id == page.id ? session.box?.frame : nil
        return found.filter { field in
            !typed.contains { field.isFilled(by: $0) } && !(editing.map { field.isFilled(by: $0) } ?? false)
        }
    }

    private func fieldButton(_ field: DetectedFormField) -> some View {
        let rect = field.frame.applying(sourceToView)
        // A box a fingertip can hit, whatever size the form drew it.
        let target = CGSize(width: max(rect.width, 44), height: max(rect.height, field.kind == .checkbox ? 44 : 30))
        // A small box keeps square corners, so it does not read as a round option button.
        let corner = min(Theme.Radius.small, max(rect.height, 8) / 4)
        return Button { tap(field) } label: {
            ZStack {
                Color.clear.contentShape(Rectangle())
                RoundedRectangle(cornerRadius: corner)
                    .fill(EditorChrome.purple.opacity(0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: corner).strokeBorder(EditorChrome.purple, lineWidth: 1.5)
                    }
                    .frame(width: max(rect.width, 8), height: max(rect.height, 8))
            }
        }
        .buttonStyle(.plain)
        .frame(width: target.width, height: target.height)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityLabel(field.label ?? (field.kind == .checkbox ? L10n.fieldFillCheckbox : L10n.fieldFillField))
        .accessibilityHint(field.kind == .checkbox ? L10n.fieldFillTickHint : L10n.fieldFillTypeHint)
        .accessibilityIdentifier("field-fill-\(field.id)")
    }

    private var bar: some View {
        HStack(spacing: Theme.Space.sm) {
            if failed {
                Text(L10n.fieldFillFailed)
            } else if let found, foundFor == page.id {
                Image(systemName: "rectangle.and.pencil.and.ellipsis").accessibilityHidden(true)
                Text(found.isEmpty ? L10n.fieldFillNone : L10n.fieldFillHint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView()
                Text(L10n.fieldFillLooking)
            }
            Spacer(minLength: Theme.Space.xs)
            Button(L10n.done) { done() }
                .accessibilityIdentifier("field-fill-done")
        }
        .font(.app(.subheadline).weight(.medium))
        .foregroundStyle(EditorChrome.navy)
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.sm)
        .frame(width: min(max(visible.width - 24, 240), 420))
        .editorFloatingSurface(radius: Theme.Radius.card)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("field-fill-bar")
        .accessibilityValue(L10n.fieldFillCount(open.count))
    }

    private func detect() async {
        if foundFor != page.id { found = nil }
        guard let renderer = model.session.environment?.renderer else { failed = true; return }
        do {
            let fields = try await renderer.detectFormFields(on: page)
            guard !Task.isCancelled else { return }
            found = fields
            foundFor = page.id
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
    }

    private func tap(_ field: DetectedFormField) {
        guard !isPlacing else { return }
        guard SubscriptionStore.shared.allows(.forms) else { model.proPaywall = .forms; return }
        isPlacing = true
        Task {
            defer { isPlacing = false }
            // Words being typed elsewhere are finished first: a session
            // holds one box at a time.
            if session.isSelected {
                guard await session.finish(undoManager: undoManager) else { return }
            }
            switch field.kind {
            case .text:
                let place = field.placement
                session.beginNew(on: page, frame: place.frame, fontSize: place.fontSize, sourceToView: sourceToView, zoom: zoom)
            case .checkbox:
                let place = field.placement
                do {
                    try await model.placeFieldText(DetectedFormField.tick, on: page, frame: place.frame,
                                                   fontSize: place.fontSize, undoManager: undoManager)
                } catch {
                    model.presentedError = .saveFailed()
                }
            }
        }
    }
}
