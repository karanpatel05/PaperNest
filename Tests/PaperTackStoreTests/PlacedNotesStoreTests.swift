import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Comments pinned to a spot, as the store keeps them: placed, moved, edited
/// in place, taken off the page, refused when the spot is not on the page,
/// and each change undone as one.
@Suite struct PlacedNotesStoreTests {
    private func page(_ store: LibraryStore) async throws -> Page {
        let item = try await store.createItem(kind: .notebook, name: "Notes", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank)),
        ], assets: [])
        return try #require(try await store.pages(of: item.id).first)
    }

    private func comments(_ store: LibraryStore, on page: Page) async throws -> [PageObject] {
        try await store.objects(on: page.id).filter { $0.commentText != nil }
    }

    @Test func aNoteIsPlacedMovedAndEditedWhereItIs() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await page(store)
        _ = try await store.setPageComment(on: page.id, replacing: nil, text: " Sign here ", spot: CommentSpot(x: 100, y: 200))
        var note = try #require(try await comments(store, on: page).first)
        #expect(note.commentText == "Sign here" && note.commentSpot == CommentSpot(x: 100, y: 200))

        _ = try await store.setPageComment(on: page.id, replacing: note, text: "Sign here", spot: CommentSpot(x: 300, y: 650))
        note = try #require(try await comments(store, on: page).first)
        #expect(note.commentSpot == CommentSpot(x: 300, y: 650))

        // New words, same spot: the plain edit keeps the note where it is.
        _ = try await store.setPageComment(on: page.id, replacing: note, text: "Sign and date here")
        note = try #require(try await comments(store, on: page).first)
        #expect(note.commentText == "Sign and date here" && note.commentSpot == CommentSpot(x: 300, y: 650))

        _ = try await store.setPageComment(on: page.id, replacing: note, text: "Sign and date here", spot: nil)
        note = try #require(try await comments(store, on: page).first)
        #expect(note.commentSpot == nil, "taken off the page, still a comment of the page")
        #expect(try await comments(store, on: page).count == 1)
    }

    @Test(arguments: [CommentSpot(x: -1, y: 10), CommentSpot(x: 10, y: 801), CommentSpot(x: .nan, y: 10),
                      CommentSpot(x: .infinity, y: 0)])
    func aSpotOffThePageIsRefusedAndNothingIsWritten(spot: CommentSpot) async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await page(store)
        let before = try await store.page(page.id)
        await #expect(throws: StoreError.invalidComment) {
            _ = try await store.setPageComment(on: page.id, replacing: nil, text: "Here", spot: spot)
        }
        #expect(try await comments(store, on: page).isEmpty)
        #expect(try await store.page(page.id)?.revision == before?.revision)
    }

    /// Its page given a smaller source since (a replaced scan, or a spot
    /// that came by sync): new words still save, and the note comes onto the
    /// page instead of the edit being refused.
    @Test func editingANoteOffItsPageBringsItOn() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await page(store)
        try await store.saveObject(PageObject(pageID: page.id, zKey: "n", payload: .comment("Here", spot: CommentSpot(x: 900, y: 50)),
                                              modifiedAt: Date()))
        let stray = try #require(try await comments(store, on: page).first)
        _ = try await store.setPageComment(on: page.id, replacing: stray, text: "Still here")
        let note = try #require(try await comments(store, on: page).first)
        #expect(note.commentText == "Still here" && note.commentSpot == CommentSpot(x: 600, y: 50))
    }

    /// The change a move makes, applied backwards, puts the note back where
    /// it was: what Undo does.
    @Test func undoingAMovePutsTheNoteBack() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await page(store)
        _ = try await store.setPageComment(on: page.id, replacing: nil, text: "Here", spot: CommentSpot(x: 50, y: 60))
        let placed = try #require(try await comments(store, on: page).first)
        let move = try await store.setPageComment(on: page.id, replacing: placed, text: "Here", spot: CommentSpot(x: 500, y: 700))
        _ = try await store.applyPageCommentChange(move.inverse)
        #expect(try await comments(store, on: page).first?.commentSpot == CommentSpot(x: 50, y: 60))
        _ = try await store.applyPageCommentChange(move)
        #expect(try await comments(store, on: page).first?.commentSpot == CommentSpot(x: 500, y: 700))
    }

    /// Moved somewhere else in the meantime (another window, a sync): the
    /// stale move is refused rather than undoing that.
    @Test func aStaleMoveIsRefused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await page(store)
        _ = try await store.setPageComment(on: page.id, replacing: nil, text: "Here", spot: CommentSpot(x: 50, y: 60))
        let stale = try #require(try await comments(store, on: page).first)
        _ = try await store.setPageComment(on: page.id, replacing: stale, text: "Here", spot: CommentSpot(x: 70, y: 80))
        await #expect(throws: StoreError.pageObjectsChanged) {
            _ = try await store.setPageComment(on: page.id, replacing: stale, text: "Here", spot: CommentSpot(x: 1, y: 1))
        }
        #expect(try await comments(store, on: page).first?.commentSpot == CommentSpot(x: 70, y: 80))
    }
}
