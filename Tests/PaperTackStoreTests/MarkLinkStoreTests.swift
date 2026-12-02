import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Links on marks (schema v18): set and taken away in one guarded write,
/// refused when they would lead nowhere, kept by everything that copies a
/// mark, and read back without ever costing a page its marks.
@Suite struct MarkLinkStoreTests {
    private func notebook(_ store: LibraryStore, name: String = "Journal", pages: Int = 3) async throws -> (LibraryItem, [Page]) {
        let item = try await store.createItem(kind: .notebook, name: name, pages: Array(repeating:
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)), count: pages), assets: [])
        return (item, try await store.pages(of: item.id))
    }

    @discardableResult
    private func stroke(_ store: LibraryStore, on page: PageID, x: Double) async throws -> PageObject {
        let last = try await store.objects(on: page).last?.zKey
        let object = PageObject(pageID: page, zKey: try SortKey.between(last, nil), payload: .ink(InkStroke(
            tool: .pen, color: .black, width: 2, points: [InkPoint(x: x, y: 100), InkPoint(x: x + 30, y: 140)])),
            modifiedAt: Date())
        try await store.saveObject(object)
        return object
    }

    private func freshPage(_ store: LibraryStore, _ id: PageID) async throws -> Page {
        try #require(try await store.page(id))
    }

    // MARK: Setting and taking away

    @Test func markLinkedTogetherShareOneLinkInOneWrite() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        let b = try await stroke(store, on: pages[0].id, x: 100)
        let other = try await stroke(store, on: pages[0].id, x: 300)
        let page = try await freshPage(store, pages[0].id)

        let result = try await store.setLink(.page(pages[2].id), on: [a, b], expectedPage: page)
        #expect(result.page.revision == page.revision + 1, "one write")
        #expect(result.objects.map(\.id) == [a.id, b.id])
        #expect(result.objects.map(\.payload) == [a.payload, b.payload], "the marks themselves are untouched")
        let groups = Set(result.objects.compactMap { $0.link?.group })
        #expect(groups.count == 1, "one badge between them")
        #expect(result.objects.allSatisfy { $0.link?.target == .page(pages[2].id) })

        // Durable the moment it returns, and the mark left out is left alone.
        let reopened = try LibraryStore(directory: dir.url)
        let stored = try await reopened.objects(on: pages[0].id)
        #expect(stored.filter { $0.link != nil }.map(\.id) == [a.id, b.id])
        #expect(stored.first { $0.id == other.id }?.link == nil)
        #expect(stored.filter { $0.link != nil } == result.objects)
    }

    @Test func aWebAddressIsKeptAndALinkCanBeTakenAway() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        let url = URL(string: "https://example.com/notes")!
        let linked = try await store.setLink(.url(url), on: [a], expectedPage: try await freshPage(store, pages[0].id))
        #expect(try await store.objects(on: pages[0].id).first?.link?.target == .url(url))

        let removed = try await store.setLink(nil, on: linked.objects, expectedPage: linked.page)
        #expect(removed.objects.first?.link == nil)
        #expect(try await store.objects(on: pages[0].id).first?.link == nil)
    }

    /// Undo puts the marks back exactly as they were, through the same
    /// guarded path every other mark edit's undo takes.
    @Test func undoingALinkPutsTheOldOneBack() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        let first = try await store.setLink(.page(pages[1].id), on: [a], expectedPage: try await freshPage(store, pages[0].id))
        let second = try await store.setLink(.page(pages[2].id), on: first.objects, expectedPage: first.page)

        _ = try await store.applyInkChanges(on: pages[0].id, saving: first.objects, replacing: second.objects, deleting: [])
        #expect(try await store.objects(on: pages[0].id) == first.objects)
    }

    // MARK: Refusals

    @Test func aStaleSelectionIsRefusedAndNothingChanges() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        let page = try await freshPage(store, pages[0].id)
        // The mark moved after the lasso picked it up.
        var moved = a
        if case .ink(var ink) = a.payload { ink.points = ink.points.map { InkPoint(x: $0.x + 5, y: $0.y) }; moved.payload = .ink(ink) }
        try await store.saveObject(moved)

        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.setLink(.page(pages[1].id), on: [a], expectedPage: page)
        }
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.setLink(.page(pages[1].id), on: [moved], expectedPage: page)
        }
        #expect(try await store.objects(on: pages[0].id).allSatisfy { $0.link == nil })
    }

    @Test func aLinkThatWouldLeadNowhereIsRefused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let (other, otherPages) = try await notebook(store, name: "Other", pages: 2)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        let page = try await freshPage(store, pages[0].id)

        for address in ["javascript:alert(1)", "file:///etc/passwd", "papertack://x", "https://"] {
            await #expect(throws: StoreError.invalidLinkTarget) {
                try await store.setLink(.url(URL(string: address)!), on: [a], expectedPage: page)
            }
        }
        await #expect(throws: StoreError.linkTargetMissing) {
            try await store.setLink(.page(PageID(rawValue: "no-such-page")), on: [a], expectedPage: page)
        }
        _ = try await store.deletePages([pages[2].id])
        await #expect(throws: StoreError.linkTargetMissing) {
            try await store.setLink(.page(pages[2].id), on: [a], expectedPage: page)
        }
        try await store.moveToRecentlyDeleted([other.id])
        await #expect(throws: StoreError.linkTargetMissing) {
            try await store.setLink(.page(otherPages[0].id), on: [a], expectedPage: page)
        }
        #expect(try await store.objects(on: pages[0].id).allSatisfy { $0.link == nil })
    }

    @Test func aPrivateCommentOrAMarkOnAnotherPageIsNotLinked() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let elsewhere = try await stroke(store, on: pages[1].id, x: 10)
        let comment = PageObject(pageID: pages[0].id, zKey: "a", payload: .comment("private"), modifiedAt: Date())
        try await store.saveObject(comment)
        let page = try await freshPage(store, pages[0].id)
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.setLink(.page(pages[2].id), on: [comment], expectedPage: page)
        }
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.setLink(.page(pages[2].id), on: [elsewhere], expectedPage: page)
        }
        await #expect(throws: StoreError.invalidOrder) {
            try await store.setLink(.page(pages[2].id), on: [], expectedPage: page)
        }
    }

    // MARK: Following

    @Test func aLinkedPageIsFoundWithItsDocumentAndNumber() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (item, pages) = try await notebook(store, pages: 4)
        let found = try #require(try await store.linkedPage(pages[2].id))
        #expect(found.item.id == item.id && found.page.id == pages[2].id && found.number == 3)
        _ = try await store.deletePages([pages[0].id])
        #expect(try await store.linkedPage(pages[2].id)?.number == 2, "numbered as the reader sees it now")
        #expect(try await store.linkedPage(pages[0].id) == nil)
        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.linkedPage(pages[2].id) == nil)
        try await store.restore([item.id])
        #expect(try await store.linkedPage(pages[2].id)?.number == 2)
    }

    // MARK: Everything that copies a mark carries its link

    @Test func duplicatingAPageKeepsWhereItsMarksLead() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (item, pages) = try await notebook(store)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        let linked = try await store.setLink(.url(URL(string: "https://example.com")!), on: [a],
                                             expectedPage: try await freshPage(store, pages[0].id))
        let change = try await store.duplicatePages([pages[0].id], in: item.id, after: pages[0].id)
        let copy = try #require(change.pages.first)
        let copied = try await store.objects(on: copy.id)
        #expect(copied.map { $0.link?.target } == [linked.objects[0].link?.target])
    }

    @Test func mergingDocumentsKeepsWhereTheirMarksLead() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (first, pages) = try await notebook(store, name: "First", pages: 2)
        let (second, _) = try await notebook(store, name: "Second", pages: 1)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        _ = try await store.setLink(.page(pages[1].id), on: [a], expectedPage: try await freshPage(store, pages[0].id))
        let merged = try await store.mergeItems([first.id, second.id], named: "Both", folderID: nil)
        let mergedPages = try await store.pages(of: merged.id)
        let copied = try await store.objects(on: mergedPages[0].id)
        #expect(copied.first?.link?.target == .page(pages[1].id), "still leads to the page it led to")
    }

    @Test func pastedCopiesKeepTheirLinks() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let link = MarkLink(group: "G", target: .page(pages[2].id))
        let copy = PageObject(pageID: pages[1].id, zKey: "a", payload: .ink(InkStroke(tool: .pen, color: .black, width: 2,
            points: [InkPoint(x: 1, y: 1), InkPoint(x: 9, y: 9)])), modifiedAt: Date(), link: link)
        let result = try await store.placeCopies([copy], on: pages[1].id)
        #expect(result.objects.first?.link == link)
        #expect(try await store.objects(on: pages[1].id).first?.link == link)
    }

    // MARK: Reading what is stored

    /// A link a later build wrote, or one damaged on the way, reads as no
    /// link — the page still opens with every mark on it.
    @Test func anUnreadableLinkCostsThePageNothing() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let (_, pages) = try await notebook(store)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        try await store.testSetRawLink(#"{"group":"g","calendarEvent":"E-1"}"#, on: a.id)
        let b = try await stroke(store, on: pages[0].id, x: 100)
        try await store.testSetRawLink("not json", on: b.id)
        let read = try await store.objects(on: pages[0].id)
        #expect(read.map(\.id) == [a.id, b.id])
        #expect(read.allSatisfy { $0.link == nil })
    }

    /// A library from v17 opens at v18 with every mark as it was, and v18
    /// adds a column only: every trigger the library had is still there.
    @Test func aLibraryFromSchemaSeventeenOpensAndTakesLinks() async throws {
        let dir = TempDirectory()
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 17 { try raw.execute(migration.sql) }
        try raw.setUserVersion(17)
        let triggers = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        let indexes = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
        raw.close()

        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        // v25 adds the recordings' sync triggers and nothing else.
        #expect(try await store.testAllTriggerNames().subtracting(RecordingTests.syncTriggers) == triggers,
                "nothing rebuilt: sync's and handwriting's triggers stay")
        #expect(try await store.testAllIndexNames() == indexes)
        let (_, pages) = try await notebook(store)
        let a = try await stroke(store, on: pages[0].id, x: 10)
        #expect(a.link == nil)
        let result = try await store.setLink(.page(pages[1].id), on: [a], expectedPage: try await freshPage(store, pages[0].id))
        #expect(try await store.objects(on: pages[0].id) == result.objects)
        #expect(try await store.integrityCheck().isEmpty)
    }
}

extension LibraryStore {
    func testSetRawLink(_ text: String, on id: PageObjectID) throws {
        try db.run("UPDATE page_objects SET link_json = ? WHERE id = ?", [.text(text), .text(id.rawValue)])
    }

    func testAllIndexNames() throws -> Set<String> {
        Set(try db.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
    }
}
