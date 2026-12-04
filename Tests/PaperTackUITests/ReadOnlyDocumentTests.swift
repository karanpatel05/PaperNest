import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackStore
@testable import PaperTackUI

/// Read Only in the document's model: read from the library on the first
/// load, written there before the window changes, the last choice kept, and
/// never told to sync.
@MainActor @Suite struct ReadOnlyDocumentTests {
    private func notebook() async throws -> (LibrarySession, AppEnvironment, ItemID, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackReadOnly-\(UUID())")
        let session = LibrarySession(libraryURL: directory)
        await session.bootstrap()
        let env = try #require(session.environment)
        let page: [LibraryStore.NewPage] = [.init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))]
        let item = try await env.store.createItem(kind: .notebook, name: "Biology", pages: page, assets: [])
        return (session, env, item.id, directory)
    }

    @Test func aDocumentLeftReadOnlyOpensReadOnly() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fresh = DocumentModel(itemID: id, session: session)
        await fresh.load()
        #expect(!fresh.isReadOnly, "opens for editing until it is locked")

        await fresh.setReadOnly(true)
        #expect(fresh.isReadOnly)
        #expect(try await env.store.isReadOnly(id), "remembered by the time the window shows it")

        let reopened = DocumentModel(itemID: id, session: session)
        await reopened.load()
        #expect(reopened.isReadOnly, "left read only, opened read only")

        await reopened.setReadOnly(false)
        #expect(try await !env.store.isReadOnly(id))
        let again = DocumentModel(itemID: id, session: session)
        await again.load()
        #expect(!again.isReadOnly)
    }

    /// A later load (sync brought a change) leaves the window's choice alone.
    @Test func onlyTheFirstLoadReadsIt() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        try await env.store.setReadOnly(true, for: id)
        await model.load()
        #expect(!model.isReadOnly)
    }

    /// On and off at once: the library and the window both end off.
    @Test func theLastChoiceWins() async throws {
        let (session, env, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let on = Task { await model.setReadOnly(true) }
        let off = Task { await model.setReadOnly(false) }
        await on.value
        await off.value
        #expect(!model.isReadOnly)
        #expect(try await !env.store.isReadOnly(id))
    }

    /// Device state, not an edit: the session is not told.
    @Test func lockingDoesNotTellSync() async throws {
        let (session, _, id, directory) = try await notebook()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let token = session.changeToken
        await model.setReadOnly(true)
        await model.setReadOnly(false)
        #expect(session.changeToken == token)
    }
}
