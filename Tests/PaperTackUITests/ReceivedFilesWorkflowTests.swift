import Foundation
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// Files sent from other apps, as the app receives them, with a stand-in
/// for the system's Inbox directory. Only the copies in that directory are
/// removed, each file is imported once however many windows ask, and nothing
/// handed over before the library opens is lost.
@MainActor @Suite(.serialized) struct ReceivedFilesWorkflowTests {
    struct Library {
        let base: URL
        let inbox: URL
        let session: LibrarySession
        let model: LibraryModel
    }

    private func library(open: Bool = true) async throws -> Library {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("received-\(UUID().uuidString)")
        let inbox = base.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let session = LibrarySession(libraryURL: base.appendingPathComponent("Library"))
        if open { await session.bootstrap() }
        return Library(base: base, inbox: inbox, session: session, model: LibraryModel(session: session))
    }

    private func pdf(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try SyntheticDocuments.textPDF(pages: ["\(name) page"]).write(to: url)
        return url
    }

    private func inInbox(_ library: Library) async throws -> [LibraryStore.ItemSummary] {
        try await #require(library.session.environment).store.items(in: .folder(.inbox))
    }

    @Test func aCopyIsImportedIntoTheInboxOpenedAndRemoved() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let copy = try pdf("Invoice.pdf", in: library.inbox)
        await library.model.receiveFiles([copy], inbox: library.inbox)
        let items = try await inInbox(library)
        #expect(items.count == 1)
        #expect(!FileManager.default.fileExists(atPath: copy.path), "the copy is still there")
        #expect(library.model.path == items.map(\.id), "the document did not open")
        let folder = try await #require(library.session.environment).store.folders().first { $0.id == .inbox }
        #expect(folder?.name == L10n.receivedInbox)
    }

    @Test func aFileFromElsewhereIsImportedAndLeftWhereItIs() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let theirs = try pdf("Theirs.pdf", in: library.base)
        await library.model.receiveFiles([theirs], inbox: library.inbox)
        #expect(try await inInbox(library).count == 1)
        #expect(FileManager.default.fileExists(atPath: theirs.path), "a file outside the Inbox was removed")
    }

    @Test func severalAtOnceShowTheInbox() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let first = try pdf("One.pdf", in: library.inbox)
        let second = try pdf("Two.pdf", in: library.inbox)
        await library.model.receiveFiles([first], inbox: library.inbox)
        #expect(try await inInbox(library).count == 2, "what was waiting came too")
        #expect(library.model.sidebarSelection == .folder(.inbox))
        #expect(!FileManager.default.fileExists(atPath: first.path) && !FileManager.default.fileExists(atPath: second.path))
    }

    /// Left behind by an app that was killed mid-import: picked up with
    /// nothing handed over.
    @Test func whatWasLeftWaitingIsPickedUp() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let copy = try pdf("Left.pdf", in: library.inbox)
        await library.model.receiveFiles(inbox: library.inbox)
        #expect(try await inInbox(library).count == 1)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    /// Two iPad windows asking at the same moment import each file once.
    @Test func twoWindowsAskingAtOnceImportEachFileOnce() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        _ = try pdf("A.pdf", in: library.inbox)
        _ = try pdf("B.pdf", in: library.inbox)
        let other = LibraryModel(session: library.session)
        async let one: Void = library.model.receiveFiles(inbox: library.inbox)
        async let two: Void = other.receiveFiles(inbox: library.inbox)
        _ = await (one, two)
        #expect(try await inInbox(library).count == 2)
        #expect(ReceivedFiles.waiting(in: library.inbox).isEmpty)
    }

    /// Handed over before the library has opened: kept, and imported once it
    /// has; the copy in the Inbox directory waits there meanwhile.
    @Test func beforeTheLibraryOpensNothingIsLost() async throws {
        let library = try await library(open: false)
        defer { try? FileManager.default.removeItem(at: library.base) }
        let theirs = try pdf("Early.pdf", in: library.base)
        let copy = try pdf("Copied.pdf", in: library.inbox)
        await library.model.receiveFiles([theirs, copy], inbox: library.inbox)
        #expect(FileManager.default.fileExists(atPath: copy.path))
        await library.session.bootstrap()
        await library.model.receiveFiles(inbox: library.inbox)
        #expect(try await inInbox(library).count == 2)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(FileManager.default.fileExists(atPath: theirs.path))
    }

    @Test func aDeletedInboxIsBroughtBackForTheNextFile() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        await library.model.receiveFiles([try pdf("First.pdf", in: library.inbox)], inbox: library.inbox)
        let env = try #require(library.session.environment)
        try await env.store.deleteFolder(.inbox)
        await library.model.receiveFiles([try pdf("Second.pdf", in: library.inbox)], inbox: library.inbox)
        #expect(try await inInbox(library).count == 1, "only the new file is in the Inbox brought back")
        #expect(try await env.store.items(in: .all).count == 2)
    }

    /// Links in the Inbox directory are not files to take: never followed,
    /// never removed.
    @Test func aLinkInTheInboxIsLeftAlone() async throws {
        let library = try await library()
        defer { try? FileManager.default.removeItem(at: library.base) }
        let target = try pdf("Target.pdf", in: library.base)
        let link = library.inbox.appendingPathComponent("Link.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        await library.model.receiveFiles(inbox: library.inbox)
        #expect(try await inInbox(library).isEmpty)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }
}
