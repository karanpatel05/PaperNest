import Foundation
import PaperNestCore

extension LibraryStore {
    /// Links marks to a page or a web address, or takes their link away, in
    /// one write: the lasso's Link to Page… and Remove Link.
    ///
    /// `objects` are the marks exactly as the editor saw them on
    /// `expectedPage`; if any has changed since, or the page has, nothing is
    /// written (`pageObjectsChanged`). They share one new link group, so they
    /// show one badge between them, whatever links some of them had before.
    ///
    /// A page must be one that is there to go to — not deleted, and not in a
    /// document in Recently Deleted (`linkTargetMissing`). An address must be
    /// one PaperNest will open (`MarkLink.isFollowable`); anything else is
    /// refused rather than stored and quietly never followed.
    ///
    /// Returns the page as it now is and the marks as saved, which is what an
    /// undo needs to put the old links back.
    public func setLink(_ target: PageLink.Target?, on objects: [PageObject],
                        expectedPage: Page) throws -> (page: Page, objects: [PageObject]) {
        guard !objects.isEmpty, Set(objects.map(\.id)).count == objects.count else { throw StoreError.invalidOrder }
        guard objects.allSatisfy({ object in
            guard object.pageID == expectedPage.id else { return false }
            if case .comment = object.payload { return false }
            return true
        }) else { throw StoreError.pageObjectsChanged }
        if case .url(let url) = target, !MarkLink.isFollowable(url) { throw StoreError.invalidLinkTarget }
        return try db.transaction {
            if case .page(let id) = target, try linkedPage(id) == nil { throw StoreError.linkTargetMissing }
            let link = target.map { MarkLink(target: $0) }
            let timestamp = now()
            let linked = objects.map { object -> PageObject in
                var changed = object
                changed.link = link
                changed.modifiedAt = timestamp
                return changed
            }
            let page = try applyInkChanges(on: expectedPage.id, saving: linked, replacing: objects,
                                           deleting: [], expectedPage: expectedPage)
            return (page, linked)
        }
    }

    /// Where a link to `pageID` leads now: the page, its document and its
    /// place in it, counted from 1. Nil when the page is deleted, or its
    /// document is in Recently Deleted or gone — a link that leads nowhere
    /// says so rather than opening the trash.
    public func linkedPage(_ pageID: PageID) throws -> LinkedPage? {
        guard let page = try page(pageID), let item = try item(page.itemID), !item.isDeleted else { return nil }
        let before = try db.query("""
            SELECT count(*) FROM pages WHERE item_id = ? AND deleted_at IS NULL
                AND (sort_key < ? OR (sort_key = ? AND id < ?))
            """, [.text(item.id.rawValue), .text(page.sortKey), .text(page.sortKey), .text(page.id.rawValue)]) { $0.int(0) }
        return LinkedPage(item: item, page: page, number: (before.first ?? 0) + 1)
    }
}

/// A page a link leads to, as it is now.
public struct LinkedPage: Hashable, Sendable {
    public var item: LibraryItem
    public var page: Page
    /// Its place in its document, counted from 1, as the reader numbers it.
    public var number: Int
}
