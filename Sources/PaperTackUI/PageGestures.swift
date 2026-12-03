import Foundation

/// Drags that belong to something on the page (a mark, a text box or its
/// callout point, a placed note, a lasso, the words being selected or their
/// handles, the zoom window's box) say when they last moved. A flick that
/// turns a document's pages (`PageViewer.swipeToTurn`) runs alongside them
/// and stands aside for any drag that moved one of these.
@MainActor enum PageGestures {
    private(set) static var lastMoved: Date?

    static func moved(at now: Date = Date()) { lastMoved = now }

    static func movedRecently(within seconds: TimeInterval = 0.35, now: Date = Date()) -> Bool {
        guard let lastMoved else { return false }
        return now.timeIntervalSince(lastMoved) < seconds
    }
}
