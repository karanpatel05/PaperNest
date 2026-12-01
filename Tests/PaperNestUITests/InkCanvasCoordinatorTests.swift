#if os(iOS)
import PencilKit
import Testing
import PaperNestCore
@testable import PaperNestUI

@MainActor @Suite struct InkCanvasCoordinatorTests {
    @Test func notebookScrollProbeRestoresNativeOneFingerNavigation() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        let host = UIViewController(); window.rootViewController = host
        let scroll = UIScrollView(frame: window.bounds)
        host.view.addSubview(scroll)
        let content = UIView(frame: CGRect(x: 0, y: 0, width: 600, height: 1600))
        scroll.addSubview(content)
        let probe = NotebookTouchScrolling.Probe(frame: .zero)
        probe.requiresTwoFingers = true
        content.addSubview(probe)
        window.isHidden = false
        for _ in 0..<10 where scroll.panGestureRecognizer.minimumNumberOfTouches != 2 {
            await Task.yield()
        }
        #expect(scroll.panGestureRecognizer.minimumNumberOfTouches == 2)
        probe.requiresTwoFingers = false; probe.configure()
        #expect(scroll.panGestureRecognizer.minimumNumberOfTouches == 1)
        probe.requiresTwoFingers = true; probe.configure()
        probe.removeFromSuperview()
        #expect(scroll.panGestureRecognizer.minimumNumberOfTouches == 1)
        window.isHidden = true
    }

    @Test func lassoAcceptsOneTouchAndCooperatesWithNotebookScrolling() {
        let surface = NotebookLassoTouchSurface.Surface(frame: .zero)
        #expect(surface.pan.minimumNumberOfTouches == 1)
        #expect(surface.pan.maximumNumberOfTouches == 1)
        let scroll = UIScrollView()
        #expect(surface.gestureRecognizer(surface.pan, shouldRecognizeSimultaneouslyWith: scroll.panGestureRecognizer))
        let guardGesture = NotebookInkNavigationGuard(target: nil, action: nil)
        #expect(guardGesture.gestureRecognizer(guardGesture, shouldRecognizeSimultaneouslyWith: scroll.panGestureRecognizer))
        #expect(guardGesture.gestureRecognizer(guardGesture, shouldRecognizeSimultaneouslyWith: UIPinchGestureRecognizer()))
    }

    @Test func eraserUsesRoundFixedWidthAndDistinctSupportedSizes() {
        let range = PKEraserTool.EraserType.fixedWidthBitmap.validWidthRange
        let sizes = [8.0, 36, 64].map { InkCanvas.eraser(mode: .precision, size: $0).width }
        #expect(sizes[0] == range.lowerBound)
        #expect(sizes[0] < sizes[1] && sizes[1] < sizes[2])
        #expect(sizes[2] == range.upperBound)
        #expect(InkCanvas.eraser(mode: .precision, size: 36).eraserType == .fixedWidthBitmap)
        #expect(InkCanvas.eraser(mode: .stroke, size: 36).eraserType == .vector)
    }

    @Test func splitNativeStrokesWithSharedSeedSaveDistinctObjects() throws {
        let pageID = PageID.make()
        let original = object(on: pageID)
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [original], sourceToView: .identity)
        let seed = try #require(canvas.drawing.strokes.first?.randomSeed)
        let conversion = InkConversion(sourceToView: .identity)
        let pieces = [
            InkStroke(tool: .pen, color: .black, width: 3,
                      points: [.init(x: 30, y: 40), .init(x: 50, y: 49, time: 0.2)]),
            InkStroke(tool: .pen, color: .black, width: 3,
                      points: [.init(x: 80, y: 61, time: 0.5), .init(x: 100, y: 70, time: 0.7)])
        ]
        canvas.drawing = PKDrawing(strokes: pieces.map { conversion.pkStroke(from: $0, seed: seed) })
        var saved: [PageObject] = []
        coordinator.onChange = { saving, _ in saved = saving }
        coordinator.canvasViewDrawingDidChange(canvas)
        #expect(saved.count == 2)
        #expect(Set(saved.map(\.id)).count == 2)
        #expect(saved.first?.id == original.id)
    }

    /// A link set while the canvas is up — by the lasso, an undo or sync —
    /// changes no stroke, but it is still a change: the canvas must save the
    /// marks back with their link, never the copies it held before.
    @Test func aLinkSetElsewhereIsKeptWhenAStrokeIsLaterErased() throws {
        let pageID = PageID.make()
        let original = object(on: pageID)
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [original], sourceToView: .identity)
        var linked = original
        linked.link = MarkLink(target: .url(URL(string: "https://example.com")!))
        coordinator.show(pageID: pageID, objects: [linked], sourceToView: .identity)

        let seed = try #require(canvas.drawing.strokes.first?.randomSeed)
        let conversion = InkConversion(sourceToView: .identity)
        let pieces = [
            InkStroke(tool: .pen, color: .black, width: 3, points: [.init(x: 30, y: 40), .init(x: 50, y: 49, time: 0.2)]),
            InkStroke(tool: .pen, color: .black, width: 3, points: [.init(x: 80, y: 61, time: 0.5), .init(x: 100, y: 70, time: 0.7)]),
        ]
        canvas.drawing = PKDrawing(strokes: pieces.map { conversion.pkStroke(from: $0, seed: seed) })
        var saved: [PageObject] = [], deleted: [PageObject] = []
        coordinator.onChange = { saving, deleting in saved = saving; deleted = deleting }
        coordinator.canvasViewDrawingDidChange(canvas)
        #expect(saved.count == 2)
        #expect(saved.allSatisfy { $0.link == linked.link }, "both pieces of the erased stroke still lead there")
        #expect(deleted.isEmpty)
    }

    /// A stroke written across the zoom window's strip is stored inside the
    /// box on the page, small, on a cropped and turned page as on any other.
    @Test(arguments: [QuarterTurns.none, .clockwise90])
    func aStrokeWrittenInTheZoomStripLandsInsideTheBox(_ rotation: QuarterTurns) throws {
        let pageID = PageID.make()
        let geometry = PageGeometry(sourceSize: CGSize(width: 600, height: 800),
                                    crop: NormalizedRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9), rotation: rotation)
        let strip = CGSize(width: 800, height: 200)
        let box = ZoomWindow.start(on: geometry.pageSize, aspect: 4)
        let map = box.sourceToStrip(geometry: geometry, stripSize: strip)
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [], sourceToView: map)
        let written = [CGPoint(x: 80, y: 100), CGPoint(x: 400, y: 60), CGPoint(x: 720, y: 140)]
        let points = written.enumerated().map { index, location in
            PKStrokePoint(location: location, timeOffset: Double(index) * 0.1, size: CGSize(width: 8, height: 8),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        canvas.drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black),
                                                      path: PKStrokePath(controlPoints: points, creationDate: Date()))])
        var saved: [PageObject] = []
        coordinator.onChange = { saving, _ in saved = saving }
        coordinator.canvasViewDrawingDidChange(canvas)
        guard case .ink(let ink)? = saved.first?.payload, let first = ink.points.first, let last = ink.points.last else {
            Issue.record("nothing was saved"); return
        }
        let rect = box.rect(aspect: 4).insetBy(dx: -0.5, dy: -0.5)
        let onPage = ink.points.map { CGPoint(x: $0.x, y: $0.y).applying(geometry.sourceToPage) }
        #expect(onPage.allSatisfy { rect.contains($0) }, "written outside the box: \(onPage)")
        let scale = strip.width / box.width
        let start = CGPoint(x: first.x, y: first.y).applying(geometry.sourceToPage)
        let end = CGPoint(x: last.x, y: last.y).applying(geometry.sourceToPage)
        #expect(abs(start.x - (box.origin.x + 80 / scale)) < 0.5 && abs(start.y - (box.origin.y + 100 / scale)) < 0.5)
        #expect(abs(end.x - (box.origin.x + 720 / scale)) < 0.5 && abs(end.y - (box.origin.y + 140 / scale)) < 0.5)
        #expect(abs(ink.width * scale - 8) < 1.5, "the pen is as wide on the page as it looked in the strip, shrunk")
    }

    /// PencilKit drops a stroke under about 2.5 points across, so a fine
    /// saved stroke — a phone's page shows ink at about 0.6× — is drawn in the
    /// canvas no narrower than it can show. A wider one keeps its width.
    @Test func aFineSavedStrokeIsDrawnWideEnoughToSee() throws {
        let conversion = InkConversion(sourceToView: CGAffineTransform(scaleX: 0.63, y: 0.63))
        let fine = InkStroke(tool: .pen, color: .black, width: 1.69, points: [.init(x: 10, y: 10), .init(x: 90, y: 12)])
        #expect(conversion.pkStroke(from: fine, seed: 1).path.allSatisfy { $0.size.width >= InkConversion.minimumPencilKitSize })
        let wide = InkStroke(tool: .pen, color: .black, width: 10, points: [.init(x: 10, y: 10), .init(x: 90, y: 12)])
        let first = try #require(conversion.pkStroke(from: wide, seed: 2).path.first)
        #expect(abs(first.size.width - 6.3) < 0.01)
    }

    /// Erasing part of a fine stroke shown wider keeps the width it was saved
    /// with; the canvas does not write its wider drawing back.
    @Test func erasingPartOfAFineStrokeKeepsItsWidth() throws {
        let pageID = PageID.make()
        let map = CGAffineTransform(scaleX: 0.63, y: 0.63)
        let fine = PageObject(pageID: pageID, zKey: "a", payload: .ink(InkStroke(
            tool: .pen, color: .black, width: 1.69,
            points: [InkPoint(x: 30, y: 40), InkPoint(x: 100, y: 70)])), modifiedAt: Date())
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [fine], sourceToView: map)
        let seed = try #require(canvas.drawing.strokes.first?.randomSeed)
        let conversion = InkConversion(sourceToView: map)
        let pieces = [
            InkStroke(tool: .pen, color: .black, width: 1.69, points: [.init(x: 30, y: 40), .init(x: 50, y: 49, time: 0.2)]),
            InkStroke(tool: .pen, color: .black, width: 1.69, points: [.init(x: 80, y: 61, time: 0.5), .init(x: 100, y: 70, time: 0.7)]),
        ]
        canvas.drawing = PKDrawing(strokes: pieces.map { conversion.pkStroke(from: $0, seed: seed) })
        var saved: [PageObject] = []
        coordinator.onChange = { saving, _ in saved = saving }
        coordinator.canvasViewDrawingDidChange(canvas)
        #expect(saved.count == 2)
        #expect(saved.allSatisfy { if case .ink(let ink) = $0.payload { abs(ink.width - 1.69) < 1e-9 } else { false } })
    }

    /// A pencil stroke that tapers to a thin tail keeps its taper when part
    /// of it is erased: each surviving point is as wide as it was, though the
    /// canvas drew the tail wider than saved.
    @Test func erasingPartOfATaperedStrokeKeepsEachPointsWidth() throws {
        let pageID = PageID.make()
        let map = CGAffineTransform(scaleX: 0.63, y: 0.63)
        // 9.5 source points at the start (6 view points), tapering to a fifth.
        let points = (0...20).map { index -> InkPoint in
            let share = Double(index) / 20
            return InkPoint(x: 30 + share * 140, y: 40, widthScale: 1 - 0.8 * share, time: share)
        }
        let tapered = InkStroke(tool: .pen, color: .black, width: 9.5, points: points)
        let original = PageObject(pageID: pageID, zKey: "a", payload: .ink(tapered), modifiedAt: Date())
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [original], sourceToView: map)
        let seed = try #require(canvas.drawing.strokes.first?.randomSeed)
        // The middle erased: what is left is the head and the thin tail.
        let conversion = InkConversion(sourceToView: map)
        let head = InkStroke(tool: .pen, color: .black, width: 9.5, points: Array(points[0...6]))
        let tail = InkStroke(tool: .pen, color: .black, width: 9.5, points: Array(points[14...20]))
        canvas.drawing = PKDrawing(strokes: [head, tail].map { conversion.pkStroke(from: $0, seed: seed) })
        var saved: [PageObject] = []
        coordinator.onChange = { saving, _ in saved = saving }
        coordinator.canvasViewDrawingDidChange(canvas)
        #expect(saved.count == 2)
        for case .ink(let ink) in saved.map(\.payload) {
            for point in ink.points {
                let expected = tapered.width * (1 - 0.8 * min(max(point.time, 0), 1))
                #expect(abs(ink.width(at: point) - expected) < 0.25,
                        "at time \(point.time): \(ink.width(at: point)) instead of \(expected)")
            }
        }
    }

    @Test func aStrokeSavedWithoutTimingKeepsItsWidthsByPlace() {
        let original = InkStroke(tool: .pen, color: .black, width: 4, points: [
            InkPoint(x: 0, y: 0, widthScale: 1), InkPoint(x: 100, y: 0, widthScale: 0.25),
        ])
        let piece = InkStroke(tool: .pen, color: .black, width: 9, points: [
            InkPoint(x: 2, y: 0, widthScale: 1), InkPoint(x: 98, y: 1, widthScale: 1),
        ])
        let kept = InkCanvas.Coordinator.keepingWidths(of: original, in: piece)
        #expect(kept.width == 4)
        #expect(kept.points.map { kept.width(at: $0) } == [4, 1])
    }

    private func object(on pageID: PageID) -> PageObject {
        PageObject(pageID: pageID, zKey: "a", payload: .ink(InkStroke(
            tool: .pen, color: .black, width: 3,
            points: [InkPoint(x: 30, y: 40), InkPoint(x: 100, y: 70)])), modifiedAt: Date())
    }

    @Test func unchangedRefreshPreservesNativeStrokeIdentity() {
        let pageID = PageID.make()
        let object = object(on: pageID)
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [object], sourceToView: .identity)
        let seeds = canvas.drawing.strokes.map(\.randomSeed)
        // Replacing the drawing destroys PencilKit's transient lasso selection.
        coordinator.show(pageID: pageID, objects: [object], sourceToView: .identity)
        #expect(canvas.drawing.strokes.map(\.randomSeed) == seeds)
    }

    @Test func staleModelRefreshDoesNotErasePendingInkMove() throws {
        let pageID = PageID.make()
        let object = object(on: pageID)
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [object], sourceToView: .identity)
        let translation = CGAffineTransform(translationX: 45, y: 25)
        canvas.drawing = canvas.drawing.transformed(using: translation)
        var saved: [PageObject] = []
        coordinator.onChange = { saving, _ in saved = saving }
        coordinator.canvasViewDrawingDidChange(canvas)
        #expect(saved.count == 1)
        let moved = canvas.drawing.dataRepresentation()
        coordinator.show(pageID: pageID, objects: [object], sourceToView: .identity)
        #expect(canvas.drawing.dataRepresentation() == moved)
        coordinator.show(pageID: pageID, objects: saved, sourceToView: .identity)
        coordinator.show(pageID: pageID, objects: saved, sourceToView: .identity)
        #expect(canvas.drawing.dataRepresentation() == moved)
    }

    @Test func externalEditAndGeometryChangesStillReload() throws {
        let pageID = PageID.make()
        var object = object(on: pageID)
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.canvas = canvas
        coordinator.show(pageID: pageID, objects: [object], sourceToView: .identity)
        let seed = try #require(canvas.drawing.strokes.first?.randomSeed)
        guard case .ink(var ink) = object.payload else { return }
        ink.points[0].x = 60
        object.payload = .ink(ink)
        coordinator.show(pageID: pageID, objects: [object], sourceToView: .identity)
        #expect(canvas.drawing.strokes.first?.randomSeed != seed)
        coordinator.show(pageID: pageID, objects: [object], sourceToView: CGAffineTransform(scaleX: 2, y: 2))
        let location = try #require(canvas.drawing.strokes.first?.path.first?.location)
        #expect(abs(location.x - 120) < 0.01)
        #expect(abs(location.y - 80) < 0.01)
    }

    /// The canvas says when it comes on screen — in a window, with a size —
    /// once each time: not before it has a size, not again for a new size,
    /// and again after it leaves its window and comes back.
    @Test func theCanvasSaysOnceEachTimeItComesOnScreen() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        let canvas = InkCanvasView()
        var shown = 0
        canvas.onShown = { shown += 1 }
        canvas.layoutIfNeeded()
        await nextTurn()
        #expect(shown == 0, "not in a window")
        window.addSubview(canvas)
        canvas.layoutIfNeeded()
        await nextTurn()
        #expect(shown == 0, "in a window, but no size yet")
        canvas.frame = window.bounds
        canvas.layoutIfNeeded()
        #expect(shown == 0, "told on the run loop's next turn, after PencilKit's own layout")
        await nextTurn()
        #expect(shown == 1)
        canvas.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        canvas.layoutIfNeeded()
        await nextTurn()
        #expect(shown == 1, "a new size is not a new appearance")
        canvas.removeFromSuperview()
        window.addSubview(canvas)
        canvas.layoutIfNeeded()
        await nextTurn()
        #expect(shown == 2, "back on screen")
        // Gone again before the next turn: nothing to tell.
        canvas.removeFromSuperview()
        window.addSubview(canvas)
        canvas.layoutIfNeeded()
        canvas.removeFromSuperview()
        await nextTurn()
        #expect(shown == 2, "it left before it could be drawn")
    }

    /// Lets the main queue run what was put on it so far.
    private func nextTurn() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    /// Strokes handed to the canvas before it is on screen are handed over
    /// again when it is, so PencilKit draws them. That must never read as an
    /// edit: nothing saved or deleted, the same strokes with the same seeds.
    @Test func strokesHandedOverAgainOnScreenAreNotAChange() async throws {
        let pageID = PageID.make()
        let first = object(on: pageID)
        var second = object(on: pageID)
        second.zKey = "b"
        guard case .ink(var ink) = second.payload else { return }
        ink.points = ink.points.map { InkPoint(x: $0.x, y: $0.y + 200) }
        second.payload = .ink(ink)
        let canvas = InkCanvasView()
        let coordinator = InkCanvas.Coordinator()
        coordinator.attach(canvas)
        canvas.delegate = coordinator
        var changes = 0
        coordinator.onChange = { _, _ in changes += 1 }
        coordinator.show(pageID: pageID, objects: [first, second], sourceToView: .identity)
        let loaded = canvas.drawing.dataRepresentation()
        #expect(canvas.drawing.strokes.count == 2)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        window.addSubview(canvas)
        canvas.frame = window.bounds
        canvas.layoutIfNeeded()
        await nextTurn()
        #expect(canvas.drawing.dataRepresentation() == loaded)
        // PencilKit's next finished render hands them over once more: still
        // the same drawing.
        coordinator.canvasViewDidFinishRendering(canvas)
        coordinator.canvasViewDidFinishRendering(canvas)
        #expect(canvas.drawing.dataRepresentation() == loaded)
        // As if PencilKit told the delegate late, after the hand-overs.
        coordinator.canvasViewDrawingDidChange(canvas)
        #expect(changes == 0, "handing the strokes over again saved or deleted something")

        // And a stroke drawn afterwards is still seen as new.
        let conversion = InkConversion(sourceToView: .identity)
        let drawn = InkStroke(tool: .pen, color: .black, width: 3,
                              points: [InkPoint(x: 300, y: 500), InkPoint(x: 400, y: 520, time: 0.2)])
        var saved: [PageObject] = []
        coordinator.onChange = { saving, _ in saved += saving }
        var drawing = canvas.drawing
        drawing.strokes.append(conversion.pkStroke(from: drawn, seed: 9_999))
        canvas.drawing = drawing
        // PencilKit may or may not have told the delegate already.
        if saved.isEmpty { coordinator.canvasViewDrawingDidChange(canvas) }
        #expect(saved.count == 1)
        window.isHidden = true
    }
}
#endif
