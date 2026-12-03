import Foundation
import Testing
@testable import PaperTackUI

/// A flick stands aside for a drag that moved something on the page: only
/// while that drag is recent.
@MainActor @Suite(.serialized) struct PageGesturesTests {
    @Test func aDragThatMovedSomethingIsRecentForAMomentOnly() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        PageGestures.moved(at: start)
        #expect(PageGestures.movedRecently(now: start.addingTimeInterval(0.2)))
        #expect(!PageGestures.movedRecently(now: start.addingTimeInterval(0.5)))
        #expect(!PageGestures.movedRecently(now: start.addingTimeInterval(60)))
    }
}
