import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// Links on marks as the lasso and the badges use them: linking is saved
/// before it returns and is one undo step, a link is followed to where it
/// leads now, and every edit of a linked mark keeps its link.
@MainActor @Suite(.serialized) struct MarkLinkWorkflowTests {
    @Test func linkingASelectionIsOneUndoStepAndTheMarksShareOneBadge() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let undo = grouped()
        let second = fixture.model.pages[1]
        try await step(undo) {
            try await fixture.model.linkSelection(fixture.objects, to: .page(second.id), on: fixture.page, undoManager: undo)
        }
        let stored = try await fixture.store.objects(on: fixture.page.id)
        #expect(stored.allSatisfy { $0.link?.target == .page(second.id) })
        #expect(Set(stored.compactMap { $0.link?.group }).count == 1)
        #expect(MarkLink.placements(in: fixture.model.selectedPageObjects).count == 1, "one badge")
        #expect(fixture.model.selectedPageObjects == stored, "the editor shows what was saved")
        #expect(undo.undoActionName == L10n.markLinkAction)

        undo.undo(); try await settled(fixture.model)
        #expect(try await fixture.store.objects(on: fixture.page.id) == fixture.objects)
        #expect(MarkLink.placements(in: fixture.model.selectedPageObjects).isEmpty)
        undo.redo(); try await settled(fixture.model)
        #expect(try await fixture.store.objects(on: fixture.page.id) == stored)
        #expect(fixture.model.presentedError == nil)
    }

    @Test func removingALinkIsUndoneToTheSameLink() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let undo = grouped()
        let url = URL(string: "https://example.com/syllabus")!
        try await step(undo) {
            try await fixture.model.linkSelection(fixture.objects, to: .url(url), on: fixture.page, undoManager: undo)
        }
        let linked = try await fixture.store.objects(on: fixture.page.id)
        let page = try #require(fixture.model.selectedPage)
        try await step(undo) {
            try await fixture.model.linkSelection(linked, to: nil, on: page, undoManager: undo)
        }
        #expect(try await fixture.store.objects(on: page.id).allSatisfy { $0.link == nil })
        #expect(undo.undoActionName == L10n.markLinkRemove)
        undo.undo(); try await settled(fixture.model)
        #expect(try await fixture.store.objects(on: page.id) == linked)
    }

    /// The lasso picked the marks up before something else changed them: the
    /// link is refused whole and nothing is written.
    @Test func aSelectionThatChangedMeanwhileIsNotLinked() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let undo = grouped()
        try await step(undo) {
            try await fixture.model.moveSelection([fixture.objects[0]], on: fixture.page, by: CGPoint(x: 10, y: 0),
                                                  undoManager: undo)
        }
        let page = try #require(fixture.model.selectedPage)
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await fixture.model.linkSelection(fixture.objects, to: .page(fixture.model.pages[1].id), on: page,
                                                  undoManager: undo)
        }
        #expect(try await fixture.store.objects(on: page.id).allSatisfy { $0.link == nil })
        #expect(undo.undoActionName != L10n.markLinkAction, "no undo step for a link that was not made")
    }

    @Test func aLinkIsFollowedToWhereItLeadsNow() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let other = try await fixture.store.createItem(kind: .notebook, name: "Reading list", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.lined)),
        ], assets: [])
        let otherPages = try await fixture.store.pages(of: other.id)
        let model = fixture.model
        let second = model.pages[1]

        let here = MarkLink(target: .page(second.id))
        #expect(await model.destination(of: here) == .page(second.id))
        #expect(await model.describe(here) == L10n.linkToPage(2))

        let there = MarkLink(target: .page(otherPages[1].id))
        #expect(await model.destination(of: there) == .otherDocument(other.id, otherPages[1].id))
        #expect(await model.describe(there) == L10n.markLinkToDocumentPage(2, "Reading list"))

        let web = MarkLink(target: .url(URL(string: "https://example.com")!))
        #expect(await model.destination(of: web) == .web(URL(string: "https://example.com")!))
        #expect(await model.destination(of: MarkLink(target: .url(URL(string: "javascript:alert(1)")!))) == .missing)

        // Gone to Recently Deleted: the link says so rather than open the bin.
        try await fixture.store.moveToRecentlyDeleted([other.id])
        #expect(await model.destination(of: there) == .missing)
        #expect(await model.describe(there) == L10n.markLinkMissing)
        // A page deleted from this document is gone too.
        _ = try await fixture.store.deletePages([second.id])
        await model.load()
        #expect(await model.destination(of: here) == .missing)
    }

    /// Following a link into another document asks for its page, then opens
    /// it as a tab; the new tab's document shows that page as it loads.
    @Test func followingALinkIntoAnotherDocumentOpensItAtThePage() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let other = try await fixture.store.createItem(kind: .notebook, name: "Other", pages: Array(repeating:
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)), count: 3), assets: [])
        let target = try await fixture.store.pages(of: other.id)[2]
        let tabs = DocumentTabs()
        #expect(await tabs.open(fixture.model.itemID, session: fixture.model.session, finish: { true }))

        fixture.model.session.requestPage(target.id, in: other.id)
        #expect(await tabs.open(other.id, session: fixture.model.session, finish: { true }))
        let opened = try #require(tabs.selected)
        #expect(opened.id == other.id)
        await opened.model.load()
        #expect(opened.model.selectedPageID == target.id)
        #expect(tabs.entries.map(\.id) == [fixture.model.itemID, other.id], "beside the document the link was in")
    }

    /// Moving, resizing, duplicating and erasing part of linked ink all keep
    /// where it leads; a duplicate gets a badge of its own.
    @Test func everyEditOfALinkedMarkKeepsItsLink() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let undo = grouped()
        let target = PageLink.Target.page(fixture.model.pages[1].id)
        try await step(undo) {
            try await fixture.model.linkSelection(fixture.objects, to: target, on: fixture.page, undoManager: undo)
        }
        var linked = try await fixture.store.objects(on: fixture.page.id)
        let group = try #require(linked.first?.link?.group)

        var page = try #require(fixture.model.selectedPage)
        try await step(undo) {
            try await fixture.model.moveSelection(linked, on: page, by: CGPoint(x: 15, y: 5), undoManager: undo)
        }
        linked = try await fixture.store.objects(on: page.id)
        #expect(linked.allSatisfy { $0.link?.group == group })

        page = try #require(fixture.model.selectedPage)
        try await step(undo) {
            try await fixture.model.scaleSelection(linked, on: page, by: 1.25, about: CGPoint(x: 50, y: 80), undoManager: undo)
        }
        linked = try await fixture.store.objects(on: page.id)
        #expect(linked.allSatisfy { $0.link?.group == group })

        page = try #require(fixture.model.selectedPage)
        var copies: [PageObject] = []
        try await step(undo) { copies = try await fixture.model.duplicateSelection(linked, on: page, undoManager: undo) }
        #expect(copies.allSatisfy { $0.link?.target == target })
        #expect(Set(copies.compactMap { $0.link?.group }).count == 1)
        #expect(copies.first?.link?.group != group, "a badge of its own")
        #expect(MarkLink.placements(in: fixture.model.selectedPageObjects).count == 2)

        // An eraser drawn across the middle of the original stroke cuts it in two.
        page = try #require(fixture.model.selectedPage)
        let objects = try await fixture.store.objects(on: page.id)
        let stroke = try #require(objects.first { $0.id == fixture.objects[0].id })
        guard case .ink(let ink) = stroke.payload else { Issue.record("still ink"); return }
        let middle = CGPoint(x: (ink.points[0].x + ink.points[1].x) / 2, y: (ink.points[0].y + ink.points[1].y) / 2)
        try await step(undo) {
            try await fixture.model.eraseInk([stroke], on: page, path: [middle], diameter: 6, mode: .precision, undoManager: undo)
        }
        let pieces = try await fixture.store.objects(on: page.id).filter {
            if case .ink = $0.payload { return $0.link?.group == group } else { return false }
        }
        #expect(pieces.count == 2, "both pieces of the cut stroke still lead there")
        #expect(fixture.model.presentedError == nil)
    }

    // MARK: Fixture

    private struct Fixture {
        let root: URL
        let store: LibraryStore
        let model: DocumentModel
        let page: Page
        let objects: [PageObject]
    }

    /// A two-page notebook whose first page holds ink, a text box and a picture.
    private func makeFixture() async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MarkLinks-\(UUID())")
        let library = LibrarySession(libraryURL: root)
        await library.bootstrap()
        let store = try #require(library.environment?.store)
        let item = try await store.createItem(kind: .notebook, name: "Links", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let model = DocumentModel(itemID: item.id, session: library)
        await model.load()
        let page = try #require(model.selectedPage)
        let ink = PageObject(pageID: page.id, zKey: "a", payload: .ink(InkStroke(tool: .pen, color: .black, width: 3,
            points: [.init(x: 50, y: 80), .init(x: 150, y: 80)])), modifiedAt: Date())
        try await store.saveObject(ink)
        _ = try await store.placeText("Linked words", on: page.id, frame: CGRect(x: 120, y: 160, width: 180, height: 70),
                                      fontSize: 21, color: .black, alignment: .leading)
        let image = try store.assets.store(SyntheticDocuments.image(width: 100, height: 60, type: .png),
                                           kind: .png, originalFilename: nil)
        _ = try await store.placeImage(image, on: page.id, frame: CGRect(x: 300, y: 300, width: 100, height: 60))
        await model.load()
        await model.loadSelectedPageObjects()
        let current = try #require(model.selectedPage)
        return Fixture(root: root, store: store, model: model, page: current,
                       objects: try await store.objects(on: current.id))
    }

    private func grouped() -> UndoManager {
        let undo = UndoManager()
        undo.groupsByEvent = false
        return undo
    }

    private func step(_ undo: UndoManager, _ work: () async throws -> Void) async throws {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        try await work()
    }

    private func settled(_ model: DocumentModel) async throws {
        for _ in 0..<150 where model.isChangingNotebookPage { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!model.isChangingNotebookPage)
    }
}
