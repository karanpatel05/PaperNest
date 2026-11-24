import CoreGraphics
import Foundation
import PaperNestCore

extension LibraryStore {
    /// Edits a picture inside a PDF page in one write: a patch over its place
    /// (a text box with no words and that one patch, `TextBox.covers`) and,
    /// when `lifted` is given, the picture itself above it as a placed image
    /// that can be moved and resized — Edit Picture. Without it, the patch
    /// alone — Remove Picture.
    ///
    /// `lifted`'s bytes come from `assets.store(…)` and their row is written
    /// in this same transaction, as `placeImage` does, so housekeeping cannot
    /// take the file in between. Refused whole (`invalidPlacement`) unless the
    /// patch is finite, opaque and on the page and the picture's frame can be
    /// drawn; `pageObjectsChanged` when the page changed since it was read.
    ///
    /// Returns the page as it now is and the objects written, the patch
    /// first, for the editor's undo history.
    public func placePictureEdit(on pageID: PageID, cover: TextCover,
                                 lifted: (staged: AssetFileStore.StagedAsset, frame: CGRect)? = nil,
                                 expectedPage: Page? = nil) throws -> (page: Page, objects: [PageObject]) {
        func usable(_ r: CGRect) -> Bool {
            r.width > 0 && r.height > 0 && [r.minX, r.minY, r.width, r.height].allSatisfy(\.isFinite)
        }
        guard usable(cover.rect), cover.color.isVisibleInkColor, cover.color.alpha == 1 else {
            throw StoreError.invalidPlacement
        }
        if let lifted {
            guard lifted.staged.kind.isDrawableImage, usable(lifted.frame) else { throw StoreError.invalidPlacement }
        }
        let timestamp = Date()
        return try db.transaction {
            guard let page = try page(pageID), let parent = try item(page.itemID), !parent.isDeleted else {
                throw StoreError.pageNotFound
            }
            if let expectedPage, page != expectedPage { throw StoreError.pageObjectsChanged }
            guard cover.rect.intersects(CGRect(origin: .zero, size: page.sourceSize)) else {
                throw StoreError.invalidPlacement
            }
            var key = try SortKey.between(try objects(on: pageID).last?.zKey, nil)
            var written = [PageObject(pageID: pageID, zKey: key, payload: .text(TextBox(
                frame: cover.rect, text: "", covers: [cover])), modifiedAt: timestamp)]
            if let lifted {
                try insertAssetRows([lifted.staged], at: timestamp)
                key = try SortKey.between(key, nil)
                written.append(PageObject(pageID: pageID, zKey: key, payload: .image(PlacedImage(
                    assetID: lifted.staged.id, frame: lifted.frame)), modifiedAt: timestamp))
            }
            return (try applyObjectChanges(on: pageID, saving: written, deleting: []), written)
        }
    }
}
