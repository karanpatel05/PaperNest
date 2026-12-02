import CoreGraphics
import Foundation
import PaperTackCore

extension LibraryStore {
    /// The most patches one edit may carry: a selection of a few paragraphs
    /// is a few dozen lines.
    public static let maximumTextCovers = 200

    /// Writes the text that replaces some of a page's own words, with the
    /// patches that hide them, in one write on top of everything the page
    /// holds — the PDF's Edit Text.
    ///
    /// Refused whole (`invalidPlacement`) unless the words are not blank, the
    /// box can be drawn, and there is at least one patch, each finite, on the
    /// page and opaque: a see-through patch would leave the old words showing
    /// under the new ones, which is the one thing this must not do.
    /// `expectedPage` is the page the selection was made on; a page cropped or
    /// turned since would put the patches somewhere else, so the write is
    /// refused (`pageObjectsChanged`).
    ///
    /// Returns the page as it now is and the box as saved, for the editor's
    /// undo history.
    public func placeTextEdit(_ box: TextBox, on pageID: PageID,
                              expectedPage: Page? = nil) throws -> (page: Page, object: PageObject) {
        func usable(_ r: CGRect) -> Bool {
            r.width > 0 && r.height > 0 && [r.minX, r.minY, r.width, r.height].allSatisfy(\.isFinite)
        }
        guard !box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              box.fontSize.isFinite, box.fontSize > 0, usable(box.frame), box.color.isVisibleInkColor,
              let covers = box.covers, !covers.isEmpty, covers.count <= Self.maximumTextCovers,
              covers.allSatisfy({ usable($0.rect) && $0.color.isVisibleInkColor && $0.color.alpha == 1 })
        else { throw StoreError.invalidPlacement }

        return try db.transaction {
            guard let page = try page(pageID), let parent = try item(page.itemID), !parent.isDeleted else {
                throw StoreError.pageNotFound
            }
            if let expectedPage, page != expectedPage { throw StoreError.pageObjectsChanged }
            let sheet = CGRect(origin: .zero, size: page.sourceSize)
            guard covers.allSatisfy({ $0.rect.intersects(sheet) }) else { throw StoreError.invalidPlacement }
            let key = try SortKey.between(try objects(on: pageID).last?.zKey, nil)
            let object = PageObject(pageID: pageID, zKey: key, payload: .text(box), modifiedAt: Date())
            return (try applyObjectChanges(on: pageID, saving: [object], deleting: []), object)
        }
    }
}
