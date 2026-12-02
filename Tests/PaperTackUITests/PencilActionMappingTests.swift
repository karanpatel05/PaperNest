#if os(iOS)
import CoreGraphics
import Testing
import UIKit
@testable import PaperTackUI

/// The reader's Apple Pencil settings, as UIKit names them, mapped into the
/// editor's actions, and the one way in for UIKit's events. Run on iOS by the
/// `PaperTack-CanvasTests` target (the `PaperTack-Canvas` scheme); there is no
/// UIKit to test against on the Mac.
@MainActor @Suite struct PencilActionMappingTests {
    @Test func eachSettingMapsToItsAction() {
        #expect(PencilAction(.switchEraser) == .switchEraser)
        #expect(PencilAction(.switchPrevious) == .switchPrevious)
        #expect(PencilAction(.showColorPalette) == .showColorPalette)
        #expect(PencilAction(.showInkAttributes) == .showInkAttributes)
        #expect(PencilAction(.ignore) == .ignore)
        if #available(iOS 17.5, *) {
            #expect(PencilAction(.showContextualPalette) == .showContextualPalette)
            #expect(PencilAction(.runSystemShortcut) == .ignore, "the system runs its own shortcut")
        }
    }

    @Test func deliveryHandsOnTheActionAndWhereThePencilWas() {
        var received: [(PencilAction, CGPoint?)] = []
        PencilInteractionHost.deliver(.switchEraser, at: CGPoint(x: 10, y: 20)) { received.append(($0, $1)) }
        PencilInteractionHost.deliver(.showColorPalette, at: nil) { received.append(($0, $1)) }
        PencilInteractionHost.deliver(.ignore, at: nil) { received.append(($0, $1)) }
        #expect(received.map(\.0) == [.switchEraser, .showColorPalette], "nothing for Ignore")
        #expect(received.first?.1 == CGPoint(x: 10, y: 20))
        #expect(received.last?.1 == nil)
    }
}
#endif
