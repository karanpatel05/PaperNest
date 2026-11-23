import CoreGraphics
import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// The Inbox that files sent from other apps arrive in: one folder with a
/// fixed id, made on first use, never doubled, and brought back if deleted.
@Suite struct ReceivedInboxTests {
    private func notebook(_ store: LibraryStore, in folder: FolderID?, name: String = "Received") async throws -> LibraryItem {
        try await store.createItem(kind: .notebook, name: name, folderID: folder, pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
    }

    @Test func madeOnceAndThenReused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let first = try await store.receivingFolder(named: "Inbox")
        let again = try await store.receivingFolder(named: "Inbox")
        #expect(first.id == .inbox && again.id == .inbox)
        #expect(first.name == "Inbox" && first.parentID == nil)
        #expect(try await store.folders().filter { $0.id == .inbox }.count == 1)
    }

    /// A folder of the user's already called Inbox keeps its name; the
    /// system one takes the next free one.
    @Test func aFolderAlreadyCalledInboxKeepsItsName() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let mine = try await store.createFolder(named: "inbox")
        let inbox = try await store.receivingFolder(named: "Inbox")
        #expect(inbox.id == .inbox && inbox.id != mine.id)
        #expect(inbox.name == "Inbox 2")
        #expect(try await store.folders().first { $0.id == mine.id }?.name == "inbox")
    }

    /// Deleting a folder moves what it held out of it; the Inbox brought back
    /// for the next file starts empty, at the top, with the same id.
    @Test func aDeletedInboxComesBackEmpty() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let parent = try await store.createFolder(named: "Archive")
        _ = try await store.receivingFolder(named: "Inbox")
        let item = try await notebook(store, in: .inbox)
        let deletedAt = Date()
        try await store.deleteFolder(.inbox)
        #expect(try await store.folders().contains { $0.id == .inbox } == false)
        #expect(try await store.item(item.id)?.folderID == nil, "what it held was moved out")

        let back = try await store.receivingFolder(named: "Inbox")
        #expect(back.id == .inbox && back.parentID == nil)
        #expect(back.modifiedAt >= deletedAt, "a change sync has to send")
        #expect(try await store.scopeCounts().folders[.inbox, default: 0] == 0)
        #expect(try await store.folders().contains { $0.id == parent.id })
    }

    @Test func aRenamedInboxStaysTheInbox() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        _ = try await store.receivingFolder(named: "Inbox")
        _ = try await store.renameFolder(.inbox, to: "Arrivals")
        let inbox = try await store.receivingFolder(named: "Inbox")
        #expect(inbox.id == .inbox && inbox.name == "Arrivals")
        #expect(try await store.folders().filter { $0.id == .inbox }.count == 1)
    }
}
