import PaperNestCore
import SwiftUI

/// Tape for studying, while reading: a tap on a strip shows what is under
/// it, another tap covers it again. Which strips are showing lives only in
/// `revealed`, the document window's state: nothing is saved, so a document
/// always opens with its tape down. A shown strip is left out of the page's
/// picture and outlined, so it can be found and tapped again.
struct TapeRevealOverlay: View {
    let model: DocumentModel
    let page: Page
    let sourceToView: CGAffineTransform
    @Binding var revealed: Set<PageObjectID>

    private var tapes: [(id: PageObjectID, stroke: InkStroke)] {
        model.selectedPageObjects.compactMap { object in
            guard object.pageID == page.id, case .ink(let stroke) = object.payload, stroke.drawsAsTape else { return nil }
            return (object.id, stroke)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(tapes, id: \.id) { tape in
                strip(tape.id, tape.stroke)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func strip(_ id: PageObjectID, _ stroke: InkStroke) -> some View {
        let outline = Self.path(of: stroke, through: sourceToView)
        let box = outline.boundingRect
        let local = outline.offsetBy(dx: -box.minX, dy: -box.minY)
        let isShown = revealed.contains(id)
        local.fill(Color.clear)
            .overlay {
                if isShown { local.stroke(Theme.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])) }
            }
            .frame(width: max(box.width, 1), height: max(box.height, 1))
            .contentShape(local)
            .onTapGesture { toggle(id) }
            .position(x: box.midX, y: box.midY)
            .accessibilityElement()
            .accessibilityLabel(L10n.tape)
            .accessibilityValue(isShown ? L10n.tapeShown : L10n.tapeHidden)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle(id) }
            .accessibilityIdentifier("tape-strip")
    }

    private func toggle(_ id: PageObjectID) {
        if revealed.contains(id) { revealed.remove(id) } else { revealed.insert(id) }
    }

    /// The strip's outline in this view's space.
    static func path(of stroke: InkStroke, through sourceToView: CGAffineTransform) -> Path {
        var path = Path()
        for polygon in Tape.outlines(of: stroke) {
            guard let first = polygon.first else { continue }
            path.move(to: first.applying(sourceToView))
            for point in polygon.dropFirst() { path.addLine(to: point.applying(sourceToView)) }
            path.closeSubpath()
        }
        return path
    }
}
