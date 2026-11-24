#if DEBUG
import Foundation
import PaperNestCore
import PaperNestStore

/// What `-PaperNestDebugOpenItem <name>` does at launch, debug builds only:
/// find the document, open it, and make sure it is the one on screen.
///
/// It used to look once and open once, and it left UI tests on Home ("the
/// notebook did not open") several times on 2026-11-23 and 24. Which way it
/// failed was not caught. A lookup that failed was swallowed; and in the
/// failures' screenshots Home showed its bottom bar, which it shows only with
/// no `homeDocument` — so on an iPhone, where the sidebar's selection is nil
/// from launch and a document opens by setting `homeDocument`, the push was
/// either never asked for or dropped and reset to nil by SwiftUI before Home
/// was ready. Both are covered: the lookup is retried, and the document is
/// opened again while the model does not show it.
@MainActor enum DebugLaunch {
    /// The document called `name`, asked for until the library answers: a
    /// lookup that throws or does not find it yet is tried again, up to
    /// `attempts` times `delay` apart, before giving up.
    static func item(named name: String, in store: LibraryStore, attempts: Int = 40,
                     delay: Duration = .milliseconds(250)) async -> ItemID? {
        for attempt in 0..<max(attempts, 1) {
            if attempt > 0 { try? await Task.sleep(for: delay) }
            if let match = try? await store.items(in: .all).first(where: { $0.item.name == name }) { return match.item.id }
        }
        return nil
    }

    /// Whether the screen shows `id`: over Home when nothing is chosen in
    /// the sidebar (an iPhone), or on top of the chosen list.
    static func isShowing(_ id: ItemID, in model: LibraryModel) -> Bool {
        model.sidebarSelection == nil ? model.homeDocument == id || model.path.last == id && !model.usesCompactNavigation
                                      : model.path.last == id
    }

    /// Opens `id`, and opens it again while the screen has not shown it yet,
    /// up to `attempts` times `delay` apart. Once it is on screen this stops:
    /// closing it afterwards, as a test or a person may, leaves it closed.
    static func open(_ id: ItemID, in model: LibraryModel, attempts: Int = 8, delay: Duration = .milliseconds(500)) async {
        model.open(id)
        for _ in 0..<attempts {
            try? await Task.sleep(for: delay)
            if isShowing(id, in: model) { return }
            model.open(id)
        }
    }
}
#endif
