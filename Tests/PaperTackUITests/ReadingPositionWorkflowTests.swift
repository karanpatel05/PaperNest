import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackStore
@testable import PaperTackUI

/// A document opens again at the page it was left at: the model reads the
/// page on its first load and keeps the page shown, a moment after it stops
/// changing; a search hit's page still wins.
@MainActor @Suite struct ReadingPositionWorkflowTests {
    private func notebook() async throws -> (URL, LibrarySession, LibraryStore, ItemID, [Page]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackReading-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let store = try #require(session.environment?.store)
        let item = try await store.createItem(kind: .notebook, name: "Lectures", pages: (0..<4).map { _ in
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))
        }, assets: [])
        return (root, session, store, item.id, try await store.pages(of: item.id))
    }

    private func saved(_ store: LibraryStore, _ item: ItemID, becomes expected: PageID?) async throws -> PageID? {
        var position = try await store.readingPosition(of: item)
        for _ in 0..<60 where position != expected {
            try await Task.sleep(for: .milliseconds(50))
            position = try await store.readingPosition(of: item)
        }
        return position
    }

    @Test func itOpensWhereItWasLeft() async throws {
        let (root, session, store, item, pages) = try await notebook()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = DocumentModel(itemID: item, session: session)
        await first.load()
        #expect(first.selectedPageID == pages[0].id, "never read: the first page")
        try await Task.sleep(for: .milliseconds(900))
        #expect(try await store.readingPosition(of: item) == nil, "opening a document is not reading it")

        // Leafed through quickly: only where it stopped is written.
        first.selectedPageID = pages[1].id
        first.selectedPageID = pages[2].id
        #expect(try await saved(store, item, becomes: pages[2].id) == pages[2].id)

        let again = DocumentModel(itemID: item, session: session)
        await again.load()
        #expect(again.selectedPageID == pages[2].id, "opened again where it was left")
    }

    @Test func aSearchHitsPageStillWins() async throws {
        let (root, session, store, item, pages) = try await notebook()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.setReadingPosition(pages[3].id, of: item)
        session.requestPage(pages[1].id, in: item)
        let document = DocumentModel(itemID: item, session: session)
        await document.load()
        #expect(document.selectedPageID == pages[1].id, "the page asked for, not the one last read")
    }

    @Test func aPageThatHasGoneOpensAtTheFirst() async throws {
        let (root, session, store, item, pages) = try await notebook()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.setReadingPosition(pages[3].id, of: item)
        _ = try await store.deletePages([pages[3].id])
        let document = DocumentModel(itemID: item, session: session)
        await document.load()
        #expect(document.selectedPageID == pages[0].id)
    }
}
