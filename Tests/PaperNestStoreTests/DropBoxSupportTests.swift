import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// What the Files folder relies on to remove a file safely: whether an item
/// someone can open holds its exact bytes, and a folder made by name inside
/// another without bringing back a deleted one.
@Suite struct DropBoxSupportTests {
    private func store() throws -> (URL, LibraryStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DropBoxSupport-\(UUID())")
        return (root, try LibraryStore(directory: root))
    }

    private func file(_ text: String, named name: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func aFileItemHoldsItsBytesUntilItIsDeleted() async throws {
        let (root, store) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try file("The nets came in full.", named: "notes.txt", in: root.appendingPathComponent("outside"))
        let id = try AssetFileStore.assetID(ofContentsOf: source)
        #expect(try await store.isAssetHeldByLiveItem(id) == false)

        let staged = try store.assets.store(contentsOf: source, kind: .file, originalFilename: "notes.txt")
        #expect(staged.id == id, "the id worked out for the file is not the one the store keeps it under")
        let item = try await store.createFileItem(named: "notes", asset: staged, uti: "public.plain-text",
                                                  originalFilename: "notes.txt")
        #expect(try await store.isAssetHeldByLiveItem(id))

        try await store.moveToRecentlyDeleted([item.id])
        #expect(try await store.isAssetHeldByLiveItem(id) == false, "Recently Deleted counted as holding it")
        #expect(try await store.isAssetReferenced(id), "the item in Recently Deleted should still reference it")
    }

    @Test func otherBytesAreNotHeld() async throws {
        let (root, store) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        let kept = try file("kept", named: "a.txt", in: root.appendingPathComponent("outside"))
        let other = try file("not kept", named: "b.txt", in: root.appendingPathComponent("outside"))
        let staged = try store.assets.store(contentsOf: kept, kind: .file, originalFilename: "a.txt")
        _ = try await store.createFileItem(named: "a", asset: staged, uti: "public.plain-text", originalFilename: "a.txt")
        #expect(try await store.isAssetHeldByLiveItem(try AssetFileStore.assetID(ofContentsOf: other)) == false)
    }

    @Test func aChildFolderIsFoundOrMadeButADeletedOneIsNotBroughtBack() async throws {
        let (root, store) = try store()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = try await store.receivingFolder(named: "Inbox")
        let made = try await store.childFolder(named: "Taxes 2026", in: inbox.id)
        #expect(made.parentID == inbox.id && made.name == "Taxes 2026")
        let again = try await store.childFolder(named: "Taxes 2026", in: inbox.id)
        #expect(again.id == made.id, "a second folder of the same name was made")

        try await store.deleteFolder(made.id)
        let fresh = try await store.childFolder(named: "Taxes 2026", in: inbox.id)
        #expect(fresh.id != made.id, "the deleted folder was brought back")
        #expect(fresh.parentID == inbox.id)
        let live = try await store.folders().filter { $0.parentID == inbox.id }
        #expect(live.map(\.name) == ["Taxes 2026"])
    }
}
