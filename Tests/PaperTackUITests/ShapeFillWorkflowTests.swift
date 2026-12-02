import Foundation
import Testing
import PaperTackCore
@testable import PaperTackUI

/// The Shapes tool's fill: off as it ships and for settings saved before it,
/// in the outline's colour light or solid, put back by Restore Defaults,
/// saved on the shape a drag makes, and kept as strong as it was when the
/// shape is recoloured.
@MainActor @Suite(.serialized) struct ShapeFillWorkflowTests {
    private let blue = RGBAColor(red: 0.1, green: 0.3, blue: 0.9)

    @Test func eachFillIsTheOutlinesColourAtItsStrength() {
        #expect(ShapeFill.none.color(for: blue) == nil)
        #expect(ShapeFill.solid.color(for: blue) == blue)
        #expect(ShapeFill.light.color(for: blue) == RGBAColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 0.25))
        let faded = RGBAColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 0.5)
        #expect(ShapeFill.light.color(for: faded)?.alpha == 0.125, "a see-through outline's fill is lighter still")
    }

    @Test func theFillIsOffUntilChosenAndRestoredOff() throws {
        var settings = EditorToolSettings()
        #expect(settings.shapeFill == .none && settings.shapeFillColor == nil)
        // A settings blob from before fills existed.
        let old = Data(#"{"shapeWidth":3,"shapeLocksAspect":true}"#.utf8)
        let decoded = try JSONDecoder().decode(EditorToolSettings.self, from: old)
        #expect(decoded.shapeFill == .none && decoded.shapeWidth == 3 && decoded.shapeLocksAspect)
        settings.shapeFill = .solid
        settings.shapeColor = blue
        #expect(settings.shapeFillColor == blue)
        let round = try JSONDecoder().decode(EditorToolSettings.self, from: JSONEncoder().encode(settings))
        #expect(round.shapeFill == .solid, "kept with the rest of the settings")
        settings.restoreDefaults(for: .shape)
        #expect(settings.shapeFill == .none)
    }

    @Test func aDraggedShapeKeepsItsFillAndARecolourKeepsItsStrength() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ShapeFill-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let id = try await LibraryModel(session: session).createNotebook(named: "Shapes", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let page = try #require(model.selectedPage)
        let light = ShapeFill.light.color(for: blue)
        try await model.addShape(to: page, kind: .ellipse, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.5, y: 0.4),
                                 color: blue, width: 2, fill: light, undoManager: nil)
        let saved = try await env.store.objects(on: page.id)
        guard case .ink(let stroke)? = saved.first?.payload else { Issue.record("no shape saved"); return }
        #expect(stroke.fill == light)

        let green = RGBAColor(red: 0.1, green: 0.7, blue: 0.2)
        let current = try #require(model.selectedPage)
        try await model.recolorSelection(saved, to: green, on: current, undoManager: nil)
        guard case .ink(let recoloured)? = try await env.store.objects(on: page.id).first?.payload else {
            Issue.record("the shape went"); return
        }
        #expect(recoloured.color == green)
        #expect(recoloured.fill == RGBAColor(red: 0.1, green: 0.7, blue: 0.2, alpha: 0.25), "still light, now green")
    }
}
