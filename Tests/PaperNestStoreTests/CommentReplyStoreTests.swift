import CoreGraphics
import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// Replies written, changed and deleted on a comment, each one change undone
/// as one; the thread kept through every other edit of the comment; stale and
/// oversized replies refused.
@Suite struct CommentReplyStoreTests {
    private func comment(in directory: URL) async throws -> (LibraryStore, PageID, PageObject) {
        let store = try LibraryStore(directory: directory)
        let book = try await store.createItem(kind: .notebook, name: "Notes", pages: [], assets: [])
        let page = try await store.addNotebookPage(.blank, to: book.id, after: nil).page
        let made = try await store.setPageComment(on: page.id, replacing: nil, text: "Check the total")
        return (store, page.id, try #require(made.after))
    }

    @Test func aReplyIsAddedChangedAndDeletedEachUndoneAsOne() async throws {
        let dir = TempDirectory()
        let (store, page, original) = try await comment(in: dir.url)
        let added = try await store.setCommentReply(on: page, comment: original, reply: nil, text: "  Agreed, fixed it \n")
        let one = try #require(added.after)
        #expect(one.commentText == "Check the total" && one.id == original.id)
        let reply = try #require(one.commentReplies.first)
        #expect(one.commentReplies.count == 1 && reply.text == "Agreed, fixed it")
        #expect(reply.author == nil, "a reply written here is nobody's by name")
        #expect(reply.date != nil)

        let second = try await store.setCommentReply(on: page, comment: one, reply: nil, text: "Thanks")
        let two = try #require(second.after)
        #expect(two.commentReplies.map(\.text) == ["Agreed, fixed it", "Thanks"], "oldest first")

        let changed = try await store.setCommentReply(on: page, comment: two, reply: reply.id, text: "Fixed in v2")
        let edited = try #require(changed.after)
        #expect(edited.commentReplies.map(\.text) == ["Fixed in v2", "Thanks"])
        #expect(edited.commentReplies.first?.id == reply.id && edited.commentReplies.first?.date == reply.date)

        let deleted = try await store.setCommentReply(on: page, comment: edited, reply: reply.id, text: nil)
        #expect(try await store.objects(on: page).first?.commentReplies.map(\.text) == ["Thanks"])

        // Each undone as one, newest first, back to the comment alone.
        for change in [deleted, changed, second, added] { _ = try await store.applyPageCommentChange(change.inverse) }
        #expect(try await store.objects(on: page) == [original])
        // And done again, the thread comes back from disk too.
        for change in [added, second, changed, deleted] { _ = try await store.applyPageCommentChange(change) }
        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.objects(on: page).first?.commentReplies.map(\.text) == ["Thanks"])
        #expect(try await store.integrityCheck().isEmpty)
    }

    @Test func deletingTheLastReplyLeavesTheCommentAsItWasStored() async throws {
        let dir = TempDirectory()
        let (store, page, original) = try await comment(in: dir.url)
        let added = try #require(try await store.setCommentReply(on: page, comment: original, reply: nil, text: "Hi").after)
        let reply = try #require(added.commentReplies.first)
        let removed = try #require(try await store.setCommentReply(on: page, comment: added, reply: reply.id, text: nil).after)
        #expect(removed.payload == .comment("Check the total"), "no empty list left behind")
    }

    /// New words, a move, and taking a note off the page all keep its thread.
    @Test func everyOtherEditOfTheCommentKeepsItsReplies() async throws {
        let dir = TempDirectory()
        let (store, page, original) = try await comment(in: dir.url)
        let threaded = try #require(try await store.setCommentReply(on: page, comment: original, reply: nil, text: "Agreed").after)
        let reworded = try #require(try await store.setPageComment(on: page, replacing: threaded, text: "Check the totals").after)
        #expect(reworded.commentReplies.map(\.text) == ["Agreed"])
        let placed = try #require(try await store.setPageComment(on: page, replacing: reworded, text: "Check the totals",
                                                                  spot: CommentSpot(x: 40, y: 60)).after)
        #expect(placed.commentSpot == CommentSpot(x: 40, y: 60) && placed.commentReplies.map(\.text) == ["Agreed"])
        let unpinned = try #require(try await store.setPageComment(on: page, replacing: placed, text: "Check the totals",
                                                                    spot: nil).after)
        #expect(unpinned.commentSpot == nil && unpinned.commentReplies.map(\.text) == ["Agreed"])
        // A reply keeps the comment's spot as it is.
        let pinnedAgain = try #require(try await store.setPageComment(on: page, replacing: unpinned, text: "Pinned",
                                                                       spot: CommentSpot(x: 5, y: 5)).after)
        let answered = try #require(try await store.setCommentReply(on: page, comment: pinnedAgain, reply: nil, text: "Seen").after)
        #expect(answered.commentSpot == CommentSpot(x: 5, y: 5) && answered.commentText == "Pinned")
    }

    @Test func aReplyToAStaleCommentIsRefused() async throws {
        let dir = TempDirectory()
        let (store, page, original) = try await comment(in: dir.url)
        let newer = try #require(try await store.setPageComment(on: page, replacing: original, text: "Newer").after)
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.setCommentReply(on: page, comment: original, reply: nil, text: "Late")
        }
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.setCommentReply(on: page, comment: newer, reply: "no-such-reply", text: "Edit")
        }
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.setCommentReply(on: page, comment: newer, reply: "no-such-reply", text: nil)
        }
        #expect(try await store.objects(on: page) == [newer])
    }

    @Test func emptyOversizedAndTooManyRepliesAreRefused() async throws {
        let dir = TempDirectory()
        let (store, page, original) = try await comment(in: dir.url)
        for text in [" \n ", String(repeating: "x", count: CommentReply.maximumLength + 1)] {
            await #expect(throws: StoreError.invalidComment) {
                try await store.setCommentReply(on: page, comment: original, reply: nil, text: text)
            }
        }
        await #expect(throws: StoreError.invalidComment) {
            try await store.setCommentReply(on: page, comment: original, reply: nil, text: nil)
        }
        // A thread already at its limit takes no more.
        var full = original
        full.payload = .comment("Check the total", replies: (0..<CommentReply.maximumCount).map { CommentReply(text: "\($0)") })
        try await store.saveObject(full)
        await #expect(throws: StoreError.invalidComment) {
            try await store.setCommentReply(on: page, comment: full, reply: nil, text: "One more")
        }
        // Something that is not a comment has no thread.
        let ink = PageObject(pageID: page, zKey: "zz", payload: .ink(InkStroke(tool: .pen, color: .black, width: 2,
                                                                              points: [InkPoint(x: 1, y: 1)])),
                             modifiedAt: Date())
        await #expect(throws: StoreError.invalidComment) {
            try await store.setCommentReply(on: page, comment: ink, reply: nil, text: "Reply")
        }
    }
}
