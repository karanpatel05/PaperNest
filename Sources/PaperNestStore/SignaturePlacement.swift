import CoreGraphics
import Foundation
import PaperNestCore

extension LibraryStore {
    /// Places every stroke in one transaction, against the exact previewed page.
    /// `target` is normalized to the displayed crop/rotation, not the source.
    ///
    /// `captions` — a printed name, today's date — are placed in the same
    /// write as typed text boxes, one line each under the signature
    /// (`SignatureCaptions`), so one undo takes all of it away. Refused on a
    /// turned page: a text box is drawn upright in the page's source, which
    /// would read sideways there.
    public func placeSignature(_ signature: SavedSignature, on expected: Page,
                               target: NormalizedRect, captions: [String] = []) throws -> (page: Page, objects: [PageObject]) {
        let lines = captions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard lines.allSatisfy({ !$0.isEmpty && $0.count <= 200 }),
              lines.isEmpty || expected.transform.rotation == .none else { throw StoreError.invalidPlacement }
        guard [target.x, target.y, target.width, target.height].allSatisfy(\.isFinite),
              target.x >= 0, target.y >= 0, target.width > 0, target.height > 0,
              target.x + target.width <= 1, target.y + target.height <= 1,
              !signature.strokes.isEmpty,
              signature.strokes.allSatisfy({ stroke in
                  stroke.width.isFinite && stroke.width > 0 && stroke.color.isVisibleInkColor &&
                  !stroke.points.isEmpty && stroke.points.allSatisfy {
                      $0.x.isFinite && $0.y.isFinite && $0.widthScale.isFinite && $0.widthScale > 0
                  }
              }) else { throw StoreError.invalidPlacement }
        return try db.transaction {
            guard let page = try page(expected.id), let parent = try item(page.itemID), !parent.isDeleted else {
                throw StoreError.pageNotFound
            }
            guard page == expected else { throw StoreError.pageObjectsChanged }
            var key = try objects(on: page.id).last?.zKey
            let timestamp = Date()
            var objects = try signature.placed(in: target, on: page.geometry.pageSize).map { stroke in
                var sourceStroke = stroke
                sourceStroke.points = stroke.points.map { point in
                    let source = CGPoint(x: point.x, y: point.y).applying(page.geometry.pageToSource)
                    var converted = point
                    converted.x = source.x
                    converted.y = source.y
                    return converted
                }
                let nextKey = try SortKey.between(key, nil)
                key = nextKey
                return PageObject(pageID: page.id, zKey: nextKey, payload: .ink(sourceStroke), modifiedAt: timestamp)
            }
            let pageSize = page.geometry.pageSize
            let frames = SignatureCaptions.frames(count: lines.count, under: target.denormalized(in: pageSize), pageSize: pageSize)
            for (text, frame) in zip(lines, frames) {
                // Not turned (refused above), so page to source is a move and
                // a scale at most: the box stays a box.
                let source = frame.applying(page.geometry.pageToSource)
                let nextKey = try SortKey.between(key, nil)
                key = nextKey
                objects.append(PageObject(pageID: page.id, zKey: nextKey,
                                          payload: .text(TextBox(frame: source, text: text, fontSize: SignatureCaptions.fontSize(for: pageSize))),
                                          modifiedAt: timestamp))
            }
            return (try applyObjectChanges(on: page.id, saving: objects, deleting: []), objects)
        }
    }
}
