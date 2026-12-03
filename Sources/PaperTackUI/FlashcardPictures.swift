import CoreGraphics
import Foundation
import ImageIO
import PaperTackCore
import PaperTackRender
import PaperTackStore
import SwiftUI

/// A picture in the card editor: the one the card has, or one just drawn
/// from the lasso and written durably that no card names yet (if the editor
/// is cancelled, the launch sweep takes the file).
struct FlashcardEditorPicture: Equatable {
    enum Source: Equatable {
        /// The picture the card has.
        case kept(AssetID)
        /// Drawn from the lasso just now.
        case staged(AssetFileStore.StagedAsset)
    }

    var source: Source
    var side: FlashcardPicture.Side
    /// The file to show; nil while it is only in iCloud.
    var url: URL?

    /// What saving does to the card's picture: from what the card had
    /// (`before`) to what the editor holds (`after`).
    static func edit(from before: FlashcardPicture?, to after: FlashcardEditorPicture?) -> FlashcardPictureEdit {
        guard let after else { return before == nil ? .unchanged : .removed }
        switch after.source {
        case .staged(let asset):
            return .staged(asset, after.side)
        case .kept(let asset):
            guard let before, before.assetID == asset else { return .unchanged }
            return before.side == after.side ? .unchanged : .side(after.side)
        }
    }
}

/// A card's picture on paper white, so ink drawn on a clear ground shows in
/// dark mode as on the page; or a word that it is still coming from iCloud.
struct FlashcardPictureView: View {
    let url: URL?
    var maxHeight: CGFloat = 180
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .padding(maxHeight > 60 ? 8 : 3)
                    .frame(maxWidth: .infinity, maxHeight: maxHeight)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            } else if url == nil {
                Label(L10n.flashcardPictureInICloud, systemImage: "icloud.and.arrow.down")
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: min(maxHeight, 44))
            }
        }
        .task(id: url) { image = url.flatMap { Self.load($0, maxPixels: maxHeight > 60 ? 1600 : 200) } }
    }

    /// Read at no more pixels than it is shown at.
    nonisolated static func load(_ url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension DocumentModel {
    /// The objects in `ids` on `page` drawn as a card's picture, as Save as
    /// Sticker draws them (a clear ground, cut to what they cover, four
    /// pixels to a point), written durably for the card's save to name.
    /// Free: a flashcard is, and this keeps nothing until the card is saved.
    func flashcardPicture(of ids: Set<PageObjectID>, on page: Page) async throws -> FlashcardEditorPicture {
        guard let store = session.environment?.store, let renderer = session.environment?.renderer,
              page.itemID == itemID else { throw StoreError.pageNotFound }
        let objects = try await store.objects(on: page.id).filter { ids.contains($0.id) }
        guard let bounds = Self.stickerBounds(of: objects, on: page) else { throw StoreError.invalidPlacement }
        let shown = page.geometry.pageSize
        let scale = min(Self.stickerPixelsPerPoint,
                        (CGFloat(PageRenderer.maxPixelCount) / max(shown.width * shown.height, 1)).squareRoot())
        let drawn = try await renderer.renderSelection(page, objectIDs: ids, pixelsPerPoint: scale)
        let cut = CGRect(x: bounds.minX * scale, y: bounds.minY * scale, width: bounds.width * scale,
                         height: bounds.height * scale).integral
            .intersection(CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        guard let picture = drawn.cropping(to: cut), let png = Self.stickerPNG(picture) else {
            throw StoreError.invalidPlacement
        }
        let staged = try store.assets.store(png, kind: .png, originalFilename: nil)
        return FlashcardEditorPicture(source: .staged(staged), side: .front,
                                      url: store.assets.url(for: staged.id, kind: staged.kind))
    }
}
