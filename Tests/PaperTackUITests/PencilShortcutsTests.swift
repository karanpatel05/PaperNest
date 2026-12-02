import CoreGraphics
import Testing
@testable import PaperTackUI

/// Apple Pencil's double-tap and squeeze: every action with Select, the pen,
/// the eraser and the lasso in hand, switching back and forth, the colour
/// palette opened and closed, and the squeeze's palette kept on screen.
@Suite struct PencilShortcutsTests {
    private func outcome(_ action: PencilAction, _ current: EditorTool, previous: EditorTool? = nil,
                         panel: EditorTool? = nil) -> PencilOutcome {
        PencilShortcuts.outcome(of: action, inHand: current, previous: previous, openPanel: panel)
    }

    @Test func theToolInHandIsSelectUnlessADrawingToolIsArmed() {
        for tool in [MacMarkupTool.pen, .highlighter, .eraser, .lasso, .shape] {
            #expect(PencilShortcuts.inHand(isMarkingUp: false, tool: tool) == .select)
        }
        #expect(PencilShortcuts.inHand(isMarkingUp: true, tool: .pen) == .pen)
        #expect(PencilShortcuts.inHand(isMarkingUp: true, tool: .highlighter) == .highlighter)
        #expect(PencilShortcuts.inHand(isMarkingUp: true, tool: .eraser) == .eraser)
        #expect(PencilShortcuts.inHand(isMarkingUp: true, tool: .lasso) == .lasso)
        #expect(PencilShortcuts.inHand(isMarkingUp: true, tool: .shape) == .shape)
    }

    @Test func switchToTheEraserAndBack() {
        #expect(outcome(.switchEraser, .select) == .take(.eraser), "the way every notebook opens")
        #expect(outcome(.switchEraser, .pen, previous: .select) == .take(.eraser))
        #expect(outcome(.switchEraser, .lasso) == .take(.eraser))
        #expect(outcome(.switchEraser, .eraser, previous: .pen) == .take(.pen), "back to what was in hand")
        #expect(outcome(.switchEraser, .eraser, previous: .highlighter) == .take(.highlighter))
        #expect(outcome(.switchEraser, .eraser, previous: .select) == .take(.select))
        #expect(outcome(.switchEraser, .eraser) == .take(.pen), "nothing before it: the pen")
        #expect(outcome(.switchEraser, .eraser, previous: .eraser) == .take(.pen))
    }

    @Test func switchToTheLastTool() {
        #expect(outcome(.switchPrevious, .highlighter, previous: .pen) == .take(.pen))
        #expect(outcome(.switchPrevious, .pen, previous: .highlighter) == .take(.highlighter))
        #expect(outcome(.switchPrevious, .pen, previous: .select) == .take(.select))
        // Nothing in hand before: Select and the pen take turns, so a
        // double-tap never does nothing.
        #expect(outcome(.switchPrevious, .select) == .take(.pen))
        #expect(outcome(.switchPrevious, .pen) == .take(.select))
        #expect(outcome(.switchPrevious, .lasso) == .take(.pen))
        #expect(outcome(.switchPrevious, .eraser, previous: .eraser) == .take(.pen))
    }

    /// Played through: each outcome taken, the tool it left becoming the one
    /// before, as the editor tracks it.
    @Test func twoDoubleTapsComeBackToWhereTheyStarted() {
        func play(_ action: PencilAction, from start: EditorTool, previous: EditorTool?) -> [EditorTool] {
            var current = start, before = previous, seen: [EditorTool] = []
            for _ in 0..<2 {
                guard case .take(let next) = outcome(action, current, previous: before) else { return seen }
                before = current
                current = next
                seen.append(current)
            }
            return seen
        }
        #expect(play(.switchEraser, from: .pen, previous: nil) == [.eraser, .pen])
        #expect(play(.switchEraser, from: .select, previous: nil) == [.eraser, .select])
        #expect(play(.switchPrevious, from: .highlighter, previous: .pen) == [.pen, .highlighter])
        #expect(play(.switchPrevious, from: .select, previous: nil) == [.pen, .select])
    }

    @Test func theColourPaletteOpensAndASecondDoubleTapClosesIt() {
        for action in [PencilAction.showColorPalette, .showInkAttributes] {
            #expect(outcome(action, .pen) == .openSettings(.pen))
            #expect(outcome(action, .highlighter) == .openSettings(.highlighter))
            #expect(outcome(action, .eraser) == .openSettings(.eraser))
            #expect(outcome(action, .select) == .openSettings(.pen), "Select has no colours: the pen's")
            #expect(outcome(action, .pen, panel: .pen) == .closeSettings)
            #expect(outcome(action, .select, panel: .pen) == .closeSettings)
            #expect(outcome(action, .highlighter, panel: .pen) == .openSettings(.highlighter))
        }
    }

    @Test func aSqueezeShowsOrHidesThePaletteAndIgnoreDoesNothing() {
        for current in [EditorTool.select, .pen, .eraser] {
            #expect(outcome(.showContextualPalette, current) == .togglePalette)
            #expect(outcome(.ignore, current) == .nothing)
        }
        #expect(PencilShortcuts.paletteTools == [.select, .pen, .highlighter, .eraser, .lasso])
    }

    @Test func thePaletteGoesAboveTheTipAndStaysOnScreen() {
        let screen = CGSize(width: 1024, height: 1366)
        let middle = PencilShortcuts.palettePosition(near: CGPoint(x: 500, y: 700), in: screen)
        #expect(middle == CGPoint(x: 500, y: 700 - PencilShortcuts.paletteSize.height), "just above the tip")
        let half = PencilShortcuts.paletteSize.width / 2
        for tip in [CGPoint(x: 0, y: 0), CGPoint(x: 1024, y: 1366), CGPoint(x: 5, y: 30), CGPoint(x: 1020, y: 900)] {
            let centre = PencilShortcuts.palettePosition(near: tip, in: screen)
            #expect(centre.x - half >= 0 && centre.x + half <= screen.width, "\(tip): \(centre)")
            #expect(centre.y - PencilShortcuts.paletteSize.height / 2 >= 0
                    && centre.y + PencilShortcuts.paletteSize.height / 2 <= screen.height, "\(tip): \(centre)")
        }
        #expect(PencilShortcuts.palettePosition(near: nil, in: screen) == CGPoint(x: 512, y: 200),
                "no tip to go by: below the toolbar, in the middle")
    }
}
