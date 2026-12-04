import Foundation
import Testing
import PaperTackCore
@testable import PaperTackUI

/// The debug launch option that opens a document: it waits for the library
/// to answer, and opens the document again when the split view took Home
/// back over it.
@MainActor @Suite(.serialized) struct DebugLaunchTests {
    private func session() async -> (URL, LibrarySession) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DebugLaunch-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        return (root, session)
    }

    /// Made a moment after the lookup starts: still found.
    @Test func aDocumentThatTurnsUpLateIsFound() async throws {
        let (root, session) = await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try #require(session.environment?.store)
        let library = LibraryModel(session: session)
        let maker = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(300))
            return try await library.createNotebook(named: "Journal", template: .blank)
        }
        // Ten seconds of asking, as the app gives it: two seconds failed in
        // full runs once other suites kept the main actor busy (2026-11-26).
        let found = await DebugLaunch.item(named: "Journal", in: store, attempts: 100, delay: .milliseconds(100))
        let made = try await maker.value
        #expect(found != nil && found == made)
    }

    @Test func aDocumentThatIsNotThereIsGivenUpOn() async throws {
        let (root, session) = await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try #require(session.environment?.store)
        #expect(await DebugLaunch.item(named: "Nowhere", in: store, attempts: 3, delay: .milliseconds(20)) == nil)
    }

    /// iPhone: opened, then the split view sets the sidebar's selection to
    /// nil (Home) over it. Opened again, over Home this time.
    @Test func aDocumentLeftBehindHomeIsOpenedAgain() async throws {
        let (root, session) = await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(session: session)
        model.usesCompactNavigation = true
        let id = try await model.createNotebook(named: "Journal", template: .blank)
        model.sidebarSelection = .all
        model.homeDocument = nil
        model.path = []
        let opening = Task { @MainActor in await DebugLaunch.open(id, in: model, attempts: 4, delay: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(10))
        #expect(model.path.last == id, "opened on top of All Documents")
        model.sidebarSelection = nil  // the split view takes Home back
        #expect(!DebugLaunch.isShowing(id, in: model), "behind Home")
        await opening.value
        #expect(model.homeDocument == id && DebugLaunch.isShowing(id, in: model), "not opened again over Home")
    }

    /// iPhone from launch: the sidebar's selection is nil and a document
    /// opens by setting `homeDocument`. A push SwiftUI drops before Home is
    /// ready resets it to nil; the document is opened again.
    @Test func aDroppedPushOverHomeIsOpenedAgain() async throws {
        let (root, session) = await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(session: session, startsAtHome: true)
        let id = try await model.createNotebook(named: "Journal", template: .blank)
        model.homeDocument = nil
        let opening = Task { @MainActor in await DebugLaunch.open(id, in: model, attempts: 4, delay: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(10))
        #expect(model.sidebarSelection == nil && model.homeDocument == id, "opened over Home")
        model.homeDocument = nil  // the push dropped and the binding reset
        await opening.value
        #expect(model.homeDocument == id, "not opened again")
    }

    /// Shown once, then closed: it stays closed.
    ///
    /// The hook stops at its first check that finds the document on screen.
    /// The test waits for that, not a fixed 120 ms, which a loaded machine
    /// could pass before the first 50 ms check had run (TEST_MATRIX, QA,
    /// 2026-12-04). With 200 checks to spare (10 s), a hook that kept going
    /// would still be running when the 5 s wait ends.
    @Test func onceShownItIsLeftAlone() async throws {
        let (root, session) = await session()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(session: session)
        let id = try await model.createNotebook(named: "Journal", template: .blank)
        model.sidebarSelection = .all
        model.path = []
        let stopped = Flag()
        let opening = Task { @MainActor in
            await DebugLaunch.open(id, in: model, attempts: 200, delay: .milliseconds(50))
            stopped.value = true
        }
        #expect(await waitFor(timeout: .seconds(5)) { stopped.value }, "the hook kept opening it after it was shown")
        #expect(model.path.last == id)
        model.path = []  // closed
        await opening.value
        #expect(model.path.isEmpty, "opened again after it had been shown and closed")
    }

    @MainActor private final class Flag { var value = false }
}
