import PaperTackCore
import SwiftUI

/// What the zoom window holds while it is open: the page it is on, its box,
/// and the size of the strip, from which the box's height follows.
///
/// Window state, not document data: nothing here is saved. Closed and opened
/// again on the same page the box is where it was; another page, or the
/// document opened again, starts it at the top-left.
@MainActor @Observable final class ZoomWindowState {
    private(set) var pageID: PageID?
    var box = ZoomWindow(origin: .zero, width: 1)
    private(set) var stripSize: CGSize = .zero
    /// While the box is dragged by its handle the page holds still under the
    /// finger rather than scrolling to follow.
    var isDragging = false
    /// Strokes begun in the strip so far, and whether one is under way: the
    /// box moves on only if no stroke has begun since the one that asked.
    var strokesBegun = 0
    var isDrawing = false

    /// The strip's width over its height; a strip not yet measured is taken
    /// as four times as wide as it is tall.
    var aspect: Double { stripSize.width > 0 && stripSize.height > 0 ? stripSize.width / stripSize.height : 4 }

    /// The id of the box on the page, which the page scrolls to keep in view.
    static let anchorID = "zoom-window-anchor"

    /// Shows `page`: on another page the box starts at the top-left margin;
    /// on the same one it is only held on the paper.
    func show(_ page: Page) {
        let size = page.geometry.pageSize
        if pageID != page.id {
            pageID = page.id
            box = .start(on: size, aspect: aspect)
        } else {
            box = box.clamped(on: size, aspect: aspect)
        }
    }

    func measure(_ size: CGSize, on page: Page) {
        guard size != stripSize, size.width > 0, size.height > 0 else { return }
        stripSize = size
        show(page)
    }

    /// One of the box's moves, on `page` as it is now.
    func move(on page: Page, _ change: (ZoomWindow, CGSize, Double) -> ZoomWindow) {
        guard pageID == page.id else { return }
        box = change(box, page.geometry.pageSize, aspect)
    }
}

#if os(iOS)
/// The zoom window's strip, along the foot of the editor: the box on the page
/// magnified, with a canvas of its own over it. What is written here is
/// stored where the box is, through the same ink path as writing on the page.
///
/// A stroke that ends in the strip's shaded right edge moves the box on, a
/// moment after the pen lifts, so a full stop or the dot of an i near the
/// edge is not cut off; starting another stroke cancels the move.
struct ZoomWindowPanel: View {
    let model: DocumentModel
    let page: Page
    let state: ZoomWindowState
    /// The ink the strip's canvas holds: what the page's own canvas holds.
    let objects: [PageObject]
    let zKeyFloor: String?
    /// With the eraser kept to one kind of ink, the rest is drawn by the
    /// picture underneath, as on the page.
    let drawsProtectedInk: Bool
    let fingerDrawing: Bool
    let tool: MacMarkupTool
    let color: RGBAColor
    let width: Double
    let eraserMode: InkEraserMode
    let style: InkDrawingStyle
    let undoManager: UndoManager?
    let close: () -> Void

    @Environment(\.displayScale) private var displayScale
    @Environment(\.pageNightMode) private var isNight
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var advance: Task<Void, Never>?

    /// How long after the pen lifts in the right edge the box moves on.
    static let advanceDelay: Duration = .milliseconds(600)
    /// The magnified page under the strip is drawn no larger than this, in
    /// pixels along its longer side: enough for paper lines and a scan.
    static let maxBackgroundPixels: CGFloat = 4_096

    private var stripHeight: CGFloat { widthClass == .compact ? 150 : 210 }

    var body: some View {
        VStack(spacing: 0) {
            controls
            strip.frame(height: stripHeight)
        }
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.separator).frame(height: 1) }
        .task(id: page.id) { state.show(page) }
        .onDisappear { advance?.cancel() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("zoom-window")
    }

    private var controls: some View {
        HStack(spacing: 2) {
            control(L10n.zoomWindowBack, "arrow.left", "zoom-window-back") {
                state.move(on: page) { $0.retreated(on: $1, aspect: $2) }
            }
            control(L10n.zoomWindowNext, "arrow.right", "zoom-window-next") {
                state.move(on: page) { $0.advanced(on: $1, aspect: $2) }
            }
            control(L10n.zoomWindowNewLine, "return", "zoom-window-newline") {
                state.move(on: page) { $0.newLine(on: $1, aspect: $2) }
            }
            Rectangle().fill(EditorChrome.border).frame(width: 1, height: 24).accessibilityHidden(true)
            control(L10n.zoomOut, "minus.magnifyingglass", "zoom-window-zoom-out") {
                state.move(on: page) { $0.zoomed(in: false, on: $1, aspect: $2) }
            }
            .disabled(!state.box.canZoom(in: false, on: page.geometry.pageSize))
            control(L10n.zoomIn, "plus.magnifyingglass", "zoom-window-zoom-in") {
                state.move(on: page) { $0.zoomed(in: true, on: $1, aspect: $2) }
            }
            .disabled(!state.box.canZoom(in: true, on: page.geometry.pageSize))
            Spacer(minLength: 0)
            control(L10n.zoomWindowClose, "xmark", "zoom-window-close", action: close)
        }
        .buttonStyle(.plain)
        .foregroundStyle(EditorChrome.navy)
        .padding(.horizontal, 8)
    }

    private func control(_ label: String, _ symbol: String, _ identifier: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .help(label)
    }

    private var strip: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let box = state.box
            let scale = box.width > 0 ? size.width / box.width : 1
            let pageSize = page.geometry.pageSize
            // A base of the strip's own size: the magnified page goes behind
            // it and the canvas over it. In a ZStack the canvas took the size
            // of the page picture, many times the strip's.
            Color.clear
                .frame(width: size.width, height: size.height)
                .background(alignment: .topLeading) {
                    PageImageView(page: page,
                                  pixelSize: min(max(pageSize.width, pageSize.height) * scale * displayScale,
                                                 Self.maxBackgroundPixels),
                                  includesInk: drawsProtectedInk,
                                  excludingObjectIDs: drawsProtectedInk ? Set(objects.map(\.id)) : [],
                                  isNight: isNight)
                        .frame(width: pageSize.width * scale, height: pageSize.height * scale)
                        .offset(x: -box.origin.x * scale, y: -box.origin.y * scale)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                // The edge a stroke ends in to move the box on.
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Theme.accent.opacity(0.08))
                        .frame(width: size.width * ZoomWindow.advanceZoneShare)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .overlay {
                    InkCanvas(pageID: page.id, objects: objects,
                              sourceToView: box.sourceToStrip(geometry: page.geometry, stripSize: size),
                              fingerDrawing: fingerDrawing, documentUndoManager: undoManager,
                              studioTool: tool, studioColor: color, studioWidth: width,
                              eraserMode: eraserMode, style: style, zKeyFloor: zKeyFloor,
                              accessibilityIdentifier: "zoom-window-canvas",
                              onBeganStroke: {
                                  state.strokesBegun += 1
                                  state.isDrawing = true
                                  advance?.cancel()
                              },
                              onEndedStroke: { state.isDrawing = false }) { saving, deleting in
                        commit(saving: saving, deleting: deleting)
                    }
                    .frame(width: size.width, height: size.height)
                    .accessibilityLabel(L10n.zoomWindowStrip)
                }
                .clipped()
            .onAppear { state.measure(size, on: page) }
            .onChange(of: size) { _, new in state.measure(new, on: page) }
        }
    }

    /// Saves what the strip's canvas drew, then — only once it is saved, so
    /// the canvas is never reloaded without it — moves the box on if a new
    /// stroke ended in the right edge. Erasing never moves it, and nor does
    /// any stroke once the next has begun: the next stroke can start before
    /// this save returns, and moving the box under it would lose it.
    private func commit(saving: [PageObject], deleting: [PageObject]) {
        let known = Set(objects.map(\.id))
        let drawn = tool == .pen || tool == .highlighter ? saving.filter { !known.contains($0.id) } : []
        let target = page
        let begun = state.strokesBegun
        Task {
            await model.changeInk(on: target.id, saving: saving, deleting: deleting, undoManager: undoManager)
            guard let end = Self.lastPoint(of: drawn), state.pageID == target.id,
                  state.strokesBegun == begun, !state.isDrawing else { return }
            let onPage = end.applying(target.geometry.sourceToPage)
            guard state.box.isInAdvanceZone(onPage, aspect: state.aspect) else { return }
            advance?.cancel()
            advance = Task {
                try? await Task.sleep(for: Self.advanceDelay)
                guard !Task.isCancelled, state.strokesBegun == begun, !state.isDrawing else { return }
                state.move(on: target) { $0.advanced(on: $1, aspect: $2) }
            }
        }
    }

    /// Where the last of `strokes` ends, in source points.
    static func lastPoint(of strokes: [PageObject]) -> CGPoint? {
        guard case .ink(let ink)? = strokes.last?.payload, let point = ink.points.last else { return nil }
        return CGPoint(x: point.x, y: point.y)
    }
}

/// The zoom window's box on the page, with a handle that drags it. Only the
/// handle takes touches, so writing beside or inside the box still writes.
struct ZoomWindowFrame: View {
    let state: ZoomWindowState
    let page: Page
    /// The page's size on screen.
    let viewSize: CGSize
    @State private var dragStart: ZoomWindow?

    var body: some View {
        let pageSize = page.geometry.pageSize
        let sx = viewSize.width / max(pageSize.width, 1), sy = viewSize.height / max(pageSize.height, 1)
        let box = state.box.rect(aspect: state.aspect)
        let shown = CGRect(x: box.minX * sx, y: box.minY * sy, width: box.width * sx, height: box.height * sy)
        // Where the box is and how wide, in page points, for tests and for
        // anyone checking where writing will land.
        let position: String = "\(Int(box.minX.rounded())), \(Int(box.minY.rounded())), \(Int(box.width.rounded()))"
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(Theme.accent.opacity(0.06))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent, lineWidth: 2) }
                .frame(width: shown.width, height: shown.height)
                .offset(x: shown.minX, y: shown.minY)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(L10n.zoomWindowArea)
                .accessibilityValue(position)
                .accessibilityIdentifier("zoom-window-frame")
                .id(ZoomWindowState.anchorID)
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Theme.accent, in: Circle())
                .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .position(x: min(shown.maxX, viewSize.width - 22), y: min(shown.maxY, viewSize.height - 22))
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        PageGestures.moved()
                        let start = dragStart ?? state.box
                        dragStart = start
                        state.isDragging = true
                        state.box = start.moved(by: CGSize(width: value.translation.width / sx,
                                                           height: value.translation.height / sy),
                                                on: pageSize, aspect: state.aspect)
                    }
                    .onEnded { _ in dragStart = nil; state.isDragging = false })
                .accessibilityLabel(L10n.zoomWindowMoveArea)
                .accessibilityIdentifier("zoom-window-handle")
        }
        .frame(width: viewSize.width, height: viewSize.height, alignment: .topLeading)
    }
}

/// Keeps the box in view as it moves: the page scrolls just enough to show it.
struct ZoomWindowFollower: View {
    let state: ZoomWindowState
    let reader: ScrollViewProxy

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: state.box) { _, _ in
                guard !state.isDragging else { return }
                withAnimation { reader.scrollTo(ZoomWindowState.anchorID) }
            }
    }
}
#endif
