import CoreGraphics
import Foundation

/// What a double-tap or a squeeze of Apple Pencil asks for: the reader's own
/// choice in Settings → Apple Pencil (`UIPencilPreferredAction`), in the
/// app's terms so the rules below can be tested on the Mac.
enum PencilAction: Equatable, Sendable {
    case switchEraser
    case switchPrevious
    case showColorPalette
    case showInkAttributes
    /// A squeeze of Apple Pencil Pro, as it ships.
    case showContextualPalette
    /// Nothing, or something the system does itself (a shortcut).
    case ignore
}

/// What the editor does about a double-tap or a squeeze.
enum PencilOutcome: Equatable, Sendable {
    /// Put this tool in hand: Select or a drawing tool.
    case take(EditorTool)
    /// Open this tool's settings, picking it up first if it is not in hand.
    case openSettings(EditorTool)
    case closeSettings
    /// Show the small tool palette at the pencil, or put it away.
    case togglePalette
    case nothing
}

/// The rules for Apple Pencil's double-tap and squeeze in the editor.
///
/// A double-tap always does something with Select in hand, which is how
/// every notebook opens: the eraser for "switch to the eraser", the pen for
/// "switch to the last tool" when there is no last tool yet, and the pen's
/// colours for "show the colour palette".
enum PencilShortcuts {
    /// The tools the palette offers, in toolbar order.
    static let paletteTools: [EditorTool] = [.select, .pen, .highlighter, .eraser, .lasso]

    /// About how large the palette is, for keeping it on screen.
    static let paletteSize = CGSize(width: 300, height: 60)

    /// The tool in hand: Select when nothing is armed, else the drawing tool.
    static func inHand(isMarkingUp: Bool, tool: MacMarkupTool) -> EditorTool {
        guard isMarkingUp else { return .select }
        switch tool {
        case .pen: return .pen
        case .highlighter: return .highlighter
        case .eraser: return .eraser
        case .lasso: return .lasso
        case .shape: return .shape
        }
    }

    /// What `action` does with `current` in hand, `previous` the tool in hand
    /// before it (nil when there has been none) and `openPanel` the tool
    /// whose settings are showing.
    static func outcome(of action: PencilAction, inHand current: EditorTool, previous: EditorTool?,
                        openPanel: EditorTool?) -> PencilOutcome {
        switch action {
        case .switchEraser:
            guard current == .eraser else { return .take(.eraser) }
            // Back to what was in hand before the eraser, or the pen.
            if let previous, previous != .eraser { return .take(previous) }
            return .take(.pen)
        case .switchPrevious:
            if let previous, previous != current { return .take(previous) }
            return .take(current == .pen ? .select : .pen)
        case .showColorPalette, .showInkAttributes:
            // Select has no colours: the pen's, picked up.
            let tool = current == .select ? EditorTool.pen : current
            return openPanel == tool ? .closeSettings : .openSettings(tool)
        case .showContextualPalette:
            return .togglePalette
        case .ignore:
            return .nothing
        }
    }

    /// Where the palette's centre goes for a squeeze at `point` (nil when the
    /// pencil was not hovering) in a view of `size`: just above the tip, so
    /// the pencil does not cover it, and wholly on screen; below the toolbar
    /// when there is no tip to go by.
    static func palettePosition(near point: CGPoint?, in size: CGSize) -> CGPoint {
        let half = CGSize(width: paletteSize.width / 2, height: paletteSize.height / 2)
        let margin: CGFloat = 8
        let wanted = point.map { CGPoint(x: $0.x, y: $0.y - paletteSize.height) }
            ?? CGPoint(x: size.width / 2, y: 200)
        let x = min(max(wanted.x, half.width + margin), max(half.width + margin, size.width - half.width - margin))
        let y = min(max(wanted.y, half.height + margin), max(half.height + margin, size.height - half.height - margin))
        return CGPoint(x: x, y: y)
    }
}
