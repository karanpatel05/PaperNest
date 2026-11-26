import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// PaperNest's folder in the Files app, as the app drains it, with a stand-in
/// folder: what is put there arrives in the library's Inbox without opening
/// anything, and leaves the folder only once an item holds its exact bytes.
@MainActor @Suite(.serialized) struct DropBoxWorkflowTests {
    struct Library {
        let base: URL
        let folder: URL
        let session: LibrarySession
        let model: LibraryModel
        @MainActor var store: LibraryStore { session.environment!.store }
    }

    private func library() async throws -> Library {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("dropbox-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let session = LibrarySession(libraryURL: base.appendingPathComponent("Library"))
        await session.bootstrap()
        ReceivedFiles.leftRecord = try #require(UserDefaults(suiteName: "dropbox-\(UUID().uuidString)"))
        return Library(base: base, folder: folder, session: session, model: LibraryModel(session: session))
    }

    /// Writes `data` as `name` (in `subfolder` if given), dated a minute ago
    /// so it counts as having finished arriving.
    @discardableResult
    private func put(_ data: Data, named name: String, in folder: URL, settled: Bool = true) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        if settled {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: url.path)
        }
        return url
    }

    private func pdf(_ text: String) -> Data { SyntheticDocuments.textPDF(pages: [text]) }

    private func items(_ library: Library, in folder: FolderID = .inbox) async throws -> [LibraryStore.ItemSummary] {
        try await library.store.items(in: .folder(folder))
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func aPDFArrivesInTheInboxAndLeavesTheFolderWithoutOpening() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let file = try put(pdf("Harbour report"), named: "Harbour report.pdf", in: library.folder)
        let shown = library.model.sidebarSelection
        await library.model.receiveFilesFolder(library.folder)
        let arrived = try await items(library)
        #expect(arrived.map(\.item.name) == ["Harbour report"])
        #expect(!exists(file), "the file is still in the folder though the library holds its bytes")
        #expect(library.model.sidebarSelection == shown && library.model.path.isEmpty, "a background drop navigated")
        #expect(library.model.importedFilePreview == nil)
    }

    /// Laid out as pages, the library does not hold the file's own bytes: it
    /// stays, and is not added again on the next look.
    @Test func aFileLaidOutAsPagesStaysAndIsNotAddedTwice() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let file = try put(Data("Minutes: the nets came in full.\n".utf8), named: "minutes.txt", in: library.folder)
        await library.model.receiveFilesFolder(library.folder)
        #expect(try await items(library).map(\.item.name) == ["minutes"])
        #expect(exists(file), "a file the library does not hold byte for byte was removed")
        await library.model.receiveFilesFolder(library.folder)
        #expect(try await items(library).count == 1, "the file left in place was added again")

        // Changed, it is tried again.
        try Data("Minutes, corrected.\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30)], ofItemAtPath: file.path)
        await library.model.receiveFilesFolder(library.folder)
        #expect(try await items(library).count == 2, "a changed file was not tried again")
    }

    @Test func aFileStillArrivingWaitsThenArrives() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let file = try put(pdf("Late"), named: "Late.pdf", in: library.folder, settled: false)
        await library.model.receiveFilesFolder(library.folder)
        #expect(try await items(library).isEmpty, "a file still arriving was taken")
        #expect(exists(file))
        // A second look is booked for it.
        #expect(await waitFor(timeout: .seconds(10)) { !FileManager.default.fileExists(atPath: file.path) },
                "it never arrived")
        #expect(try await items(library).map(\.item.name) == ["Late"])
    }

    /// A folder put there becomes a folder inside the Inbox, with every file
    /// anywhere inside it; the emptied folder goes.
    @Test func aDroppedFolderBecomesAFolderInTheInbox() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let dropped = library.folder.appendingPathComponent("Taxes 2026", isDirectory: true)
        try put(pdf("Receipt one"), named: "Receipt one.pdf", in: dropped)
        try put(pdf("Receipt two"), named: "Receipt two.pdf", in: dropped.appendingPathComponent("March"))
        await library.model.receiveFilesFolder(library.folder)
        let folders = try await library.store.folders().filter { $0.parentID == .inbox }
        let taxes = try #require(folders.first { $0.name == "Taxes 2026" }, "\(folders.map(\.name))")
        #expect(Set(try await items(library, in: taxes.id).map(\.item.name)) == ["Receipt one", "Receipt two"])
        #expect(try await items(library).isEmpty, "the files went to the Inbox itself")
        #expect(!exists(dropped), "the emptied folder is still there")
    }

    /// The same bytes again (a drain cut short after importing them, or a
    /// second copy): not added twice, and the file goes.
    @Test func bytesAlreadyInTheLibraryAreNotAddedAgain() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let data = pdf("Once")
        try put(data, named: "Once.pdf", in: library.folder)
        await library.model.receiveFilesFolder(library.folder)
        let again = try put(data, named: "Once again.pdf", in: library.folder)
        await library.model.receiveFilesFolder(library.folder)
        #expect(try await items(library).map(\.item.name) == ["Once"])
        #expect(!exists(again))
    }

    @Test func theSystemInboxHiddenFilesAndLinksAreLeftAlone() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let inInbox = try put(pdf("Sent"), named: "Sent.pdf", in: library.folder.appendingPathComponent("Inbox"))
        let hidden = try put(pdf("Hidden"), named: ".Hidden.pdf", in: library.folder)
        let target = try put(pdf("Target"), named: "Target.pdf", in: library.base)
        let link = library.folder.appendingPathComponent("Link.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        await library.model.receiveFilesFolder(library.folder)
        #expect(try await library.store.items(in: .all).isEmpty)
        #expect(exists(inInbox) && exists(hidden) && exists(target))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil, "the link was removed")
    }

    /// The same rule for a copy another app sent: laid out as pages, it
    /// stays in the Inbox directory and is not imported again.
    @Test func aSentCopyLaidOutAsPagesStaysAndIsNotImportedAgain() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let inbox = library.folder.appendingPathComponent("Inbox", isDirectory: true)
        let copy = try put(Data("Notes from the meeting.\n".utf8), named: "notes.txt", in: inbox)
        await library.model.receiveFiles(inbox: inbox)
        #expect(try await items(library).map(\.item.name) == ["notes"])
        #expect(exists(copy), "a copy the library does not hold byte for byte was removed")
        await library.model.receiveFiles(inbox: inbox)
        #expect(try await items(library).count == 1, "the copy left in place was imported again")
    }
}
