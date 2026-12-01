import CoreGraphics
import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// Pages whose PDF notes were taken in (schema v19): created with their notes
/// as pinned comments in one write, the flag carried by every copy of a page
/// and by sync, reset by new paper and put back by undo.
@Suite struct PDFNotesStoreTests {
    /// A staged "PDF" asset: the store keeps bytes by hash and does not read them.
    private func pdfAsset(_ store: LibraryStore) throws -> AssetFileStore.StagedAsset {
        try store.assets.store(Data("%PDF-1.7 synthetic \(UUID().uuidString)".utf8), kind: .pdf, originalFilename: "Doc.pdf")
    }

    private func notedPage(_ asset: AssetFileStore.StagedAsset, index: Int = 0, notes: [PDFNote]) -> LibraryStore.NewPage {
        .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: index),
              pdfNotesTakenIn: true, notes: notes)
    }

    @Test func notesArePutOnTheNewPageAsPinnedCommentsInOneWrite() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let long = String(repeating: "é", count: 10_050)
        let item = try await store.createItem(kind: .document, name: "Doc", pages: [
            notedPage(asset, notes: [
                PDFNote(text: "  Check the total  ", spot: CommentSpot(x: 110, y: 182)),
                PDFNote(text: "   ", spot: CommentSpot(x: 10, y: 10)),
                PDFNote(text: long, spot: CommentSpot(x: 5_000, y: -20)),
            ]),
        ], assets: [asset])
        let page = try #require(try await store.pages(of: item.id).first)
        #expect(page.pdfNotesTakenIn)
        let comments = try await store.objects(on: page.id)
        #expect(comments.map(\.commentText) == ["Check the total", String(repeating: "é", count: 10_000)],
                "trimmed, blank left out, cut at the comment limit")
        #expect(comments.map(\.commentSpot) == [CommentSpot(x: 110, y: 182), CommentSpot(x: 612, y: 0)],
                "a spot off the page is brought onto it")
        #expect(page.revision == 1, "comments, so the page itself is unchanged")
        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.pages(of: item.id).first?.pdfNotesTakenIn == true)
        #expect(try await reopened.objects(on: page.id) == comments)
    }

    @Test func atMostTwoHundredNotesAreTakenFromOnePage() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let many = (0..<250).map { PDFNote(text: "Note \($0)", spot: CommentSpot(x: 10, y: Double($0))) }
        let item = try await store.createItem(kind: .document, name: "Doc", pages: [notedPage(asset, notes: many)], assets: [asset])
        let page = try #require(try await store.pages(of: item.id).first)
        #expect(try await store.objects(on: page.id).count == LibraryStore.maximumPDFNotesPerPage)
    }

    /// A copy of a page carries its notes, so it carries the flag that says the
    /// PDF's own copies are not drawn; a page made from nothing has neither.
    @Test func everyCopyOfAPageKeepsTheFlagAndItsNotes() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Doc", pages: [
            notedPage(asset, notes: [PDFNote(text: "Keep me", spot: CommentSpot(x: 100, y: 100))]),
        ], assets: [asset])
        let original = try #require(try await store.pages(of: item.id).first)

        let duplicated = try await store.duplicatePages([original.id], in: item.id, after: original.id)
        let copy = try #require(duplicated.pages.first)
        #expect(copy.pdfNotesTakenIn)
        #expect(try await store.objects(on: copy.id).compactMap(\.commentText) == ["Keep me"])

        let other = try await store.createItem(kind: .notebook, name: "Notes", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        let merged = try await store.mergeItems([item.id, other.id], named: "Both", folderID: nil)
        let mergedPages = try await store.pages(of: merged.id)
        #expect(mergedPages.map(\.pdfNotesTakenIn) == [true, true, false])
    }

    /// New paper has not had its notes taken in; undoing the replacement puts
    /// back the old paper and its flag.
    @Test func replacingAPageClearsTheFlagAndUndoPutsItBack() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Doc", pages: [notedPage(asset, notes: [])], assets: [asset])
        let page = try #require(try await store.pages(of: item.id).first)
        let image = try store.assets.store(Data("png bytes \(UUID().uuidString)".utf8), kind: .png, originalFilename: nil)
        let change = try await store.replacePage(page.id, with: .init(sourceSize: CGSize(width: 600, height: 800),
                                                                      content: .image(image.id), transform: .identity),
                                                 inserting: [], assets: [image])
        #expect(try await store.page(page.id)?.pdfNotesTakenIn == false)
        try await store.revertPageReplacement(change)
        #expect(try await store.page(page.id)?.pdfNotesTakenIn == true)
        try await store.reapplyPageReplacement(change)
        #expect(try await store.page(page.id)?.pdfNotesTakenIn == false)
    }

    /// The flag goes out as a page field only when it is set, and a page record
    /// from a build without the field cannot clear it for the same paper.
    @Test func theFlagTravelsAsAPageFieldAndStaysForTheSamePaper() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Doc", pages: [
            notedPage(asset, notes: []),
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 1)),
        ], assets: [asset])
        let pages = try await store.pages(of: item.id)
        let flagged = try #require(try await store.syncSnapshot(SyncRecordKey(.page, pages[0].id.rawValue)))
        let plain = try #require(try await store.syncSnapshot(SyncRecordKey(.page, pages[1].id.rawValue)))
        #expect(flagged.int("pdfNotes") == 1)
        #expect(plain.fields["pdfNotes"] == nil, "an ordinary page goes out exactly as before")

        // From a build that does not know the field: the same paper keeps it.
        var old = flagged
        old.fields["pdfNotes"] = nil
        _ = try await store.testSyncWrite(old)
        #expect(try await store.page(pages[0].id)?.pdfNotesTakenIn == true)
        // Another device took the notes of the plain page in.
        var taken = plain
        taken.fields["pdfNotes"] = .int(1)
        _ = try await store.testSyncWrite(taken)
        #expect(try await store.page(pages[1].id)?.pdfNotesTakenIn == true)
        // New paper takes the record's word.
        var replaced = old
        replaced.fields["pdfIndex"] = .int(2)
        _ = try await store.testSyncWrite(replaced)
        #expect(try await store.page(pages[0].id)?.pdfNotesTakenIn == false)
    }

    /// A library from v18 opens at v19 with every page as it was, and v19 adds
    /// a column only: every trigger and index the library had is still there.
    @Test func aLibraryFromSchemaEighteenOpensAndKeepsDrawingItsPDFNotes() async throws {
        let dir = TempDirectory()
        let raw = try SQLiteDatabase(path: dir.url.appendingPathComponent(LibraryStore.databaseFilename).path)
        for migration in Schema.migrations where migration.version <= 18 { try raw.execute(migration.sql) }
        try raw.setUserVersion(18)
        let triggers = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
        let indexes = Set(try raw.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
        raw.close()

        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.schemaVersion() == Schema.latestVersion)
        // v25 adds the recordings' sync triggers and nothing else.
        #expect(try await store.testPDFNotesTriggers().subtracting(RecordingTests.syncTriggers) == triggers,
                "nothing rebuilt: sync's and handwriting's triggers stay")
        #expect(try await store.testPDFNotesIndexes() == indexes)
        let asset = try pdfAsset(store)
        let item = try await store.createItem(kind: .document, name: "Doc", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        #expect(try await store.pages(of: item.id).first?.pdfNotesTakenIn == false)
        #expect(try await store.integrityCheck().isEmpty)
    }
}

extension LibraryStore {
    func testSyncWrite(_ record: SyncRecord) throws -> SyncWriteEffect {
        try db.transaction { try syncWriteRow(record) }
    }

    func testPDFNotesTriggers() throws -> Set<String> {
        Set(try db.query("SELECT name FROM sqlite_master WHERE type = 'trigger'") { $0.text(0) })
    }

    func testPDFNotesIndexes() throws -> Set<String> {
        Set(try db.query("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) })
    }
}
