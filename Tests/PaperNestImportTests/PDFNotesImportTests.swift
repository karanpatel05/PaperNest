import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestImport

/// A PDF's own sticky notes taken in as PaperNest's notes when it is
/// imported: each becomes a comment pinned where its icon sat, a reply joins
/// the note it answers, and nothing that is not a note is touched.
@Suite struct PDFNotesImportTests {
    private func library() throws -> (URL, LibraryStore) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PDFNotes-\(UUID().uuidString)")
        return (url, try LibraryStore(directory: url))
    }

    private func comments(_ store: LibraryStore, _ page: PageID) async throws -> [(text: String, spot: CommentSpot?)] {
        try await store.objects(on: page).compactMap { object in
            object.commentText.map { ($0, object.commentSpot) }
        }
    }

    @Test func notesBecomePinnedCommentsAndNothingElseIsTaken() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = SyntheticDocuments.notesPDF(pages: [
            (text: "Quarterly report", notes: [
                SyntheticNote("Check the total", rect: CGRect(x: 100, y: 600, width: 20, height: 20), author: "Ana"),
                SyntheticNote("Révisez la date", rect: CGRect(x: 400, y: 200, width: 24, height: 24)),
                SyntheticNote("Agreed, fixed it", rect: CGRect(x: 100, y: 600, width: 20, height: 20), author: "Ben", replyTo: 0),
                SyntheticNote("Hidden by its author", rect: CGRect(x: 50, y: 50, width: 20, height: 20), hidden: true),
                SyntheticNote("Accepted", rect: CGRect(x: 100, y: 600, width: 20, height: 20), replyTo: 0, state: "Accepted"),
                SyntheticNote("   ", rect: CGRect(x: 300, y: 300, width: 20, height: 20)),
            ], freeText: "A typed box on the page"),
            (text: "Second page", notes: [], freeText: nil),
        ])
        let item = try await DocumentImporter(store: store).importItem(.data(data, name: "Report.pdf"))
        let pages = try await store.pages(of: item.id)
        #expect(pages.count == 2)
        #expect(pages.allSatisfy { $0.pdfNotesTakenIn }, "every imported PDF page has its notes taken in")

        let first = try await comments(store, pages[0].id)
        #expect(first.map(\.text) == ["Check the total\n\nBen: Agreed, fixed it", "Révisez la date"])
        // Where each icon sat: the centre of its box, in the page's source
        // space with a top-left origin (792 points tall).
        #expect(first[0].spot == CommentSpot(x: 110, y: 792 - 610))
        #expect(first[1].spot == CommentSpot(x: 412, y: 792 - 212))
        #expect(try await comments(store, pages[1].id).isEmpty)
        // The typed box is a mark on the page, not a note: nothing became of it.
        #expect(try await store.objects(on: pages[0].id).count == 2)
    }

    /// On a page the file turns, a note is pinned where the reader sees it.
    @Test(arguments: [90, 180, 270]) func aNoteOnATurnedPageIsPinnedWhereTheReaderSeesIt(_ rotation: Int) async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let box = CGRect(x: 100, y: 600, width: 20, height: 20)
        let data = SyntheticDocuments.notesPDF(pages: [(text: "Turned", notes: [SyntheticNote("Here", rect: box)], freeText: nil)],
                                               rotation: rotation)
        let item = try await DocumentImporter(store: store).importItem(.data(data, name: "Turned.pdf"))
        let page = try #require(try await store.pages(of: item.id).first)
        let spot = try #require(try await comments(store, page.id).first?.spot)
        let expected = CGPoint(x: box.midX, y: box.midY)
            .applying(PageGeometry.pdfToSource(box: CGRect(x: 0, y: 0, width: 612, height: 792), rotationDegrees: rotation))
        #expect(abs(spot.x - expected.x) < 0.01 && abs(spot.y - expected.y) < 0.01)
        #expect(spot.isValid(in: page.sourceSize))
    }

    @Test func aPDFWithoutNotesImportsAsBefore() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await DocumentImporter(store: store)
            .importItem(.data(SyntheticDocuments.textPDF(pages: ["Plain"]), name: "Plain.pdf"))
        let page = try #require(try await store.pages(of: item.id).first)
        #expect(try await store.objects(on: page.id).isEmpty)
        #expect(page.pdfNotesTakenIn)
    }

    /// Add Pages takes in the added pages' notes too.
    @Test func addedPagesHaveTheirNotesTakenIn() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let importer = DocumentImporter(store: store)
        let item = try await importer.importItem(.data(SyntheticDocuments.textPDF(pages: ["First"]), name: "Doc.pdf"))
        let added = try await importer.insertPages(
            from: .data(SyntheticDocuments.notesPDF(pages: [(text: "Added", notes: [
                SyntheticNote("On the added page", rect: CGRect(x: 200, y: 400, width: 20, height: 20)),
            ], freeText: nil)]), name: "More.pdf"), into: item.id, after: nil)
        #expect(added.count == 1 && added[0].pdfNotesTakenIn)
        #expect(try await comments(store, added[0].id).map(\.text) == ["On the added page"])
    }
}
