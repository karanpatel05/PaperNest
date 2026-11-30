import CoreGraphics
import Foundation
import Observation
import PaperNestCore
import PaperNestStore

/// Your own stickers, for the Stickers panel: the pictures kept to place
/// again (saved picture stamps — a lasso selection saved as a sticker, or a
/// picture kept in the Stamp sheet), newest first, with small pictures of
/// them. Read again each time the panel opens.
@MainActor @Observable
final class StickerShelf {
    let document: DocumentModel
    private(set) var stickers: [SavedPictureStamp] = []
    private(set) var thumbnails: [SavedPictureStampID: CGImage] = [:]

    init(document: DocumentModel) {
        self.document = document
    }

    private var store: LibraryStore? { document.session.environment?.store }

    func load() async {
        guard let store else { return }
        stickers = (try? await store.savedPictureStamps()) ?? stickers
        for sticker in stickers where thumbnails[sticker.id] == nil {
            let url = store.assets.url(for: sticker.assetID, kind: sticker.kind)
            thumbnails[sticker.id] = await Task.detached(priority: .userInitiated) {
                StampModel.thumbnail(of: url, maxPixelSize: 160)
            }.value
        }
    }

    /// Puts `sticker` on `page` as a placed image.
    func place(_ sticker: SavedPictureStamp, on page: Page, undoManager: UndoManager?) async {
        do {
            try await document.placeSavedSticker(sticker, on: page, undoManager: undoManager)
        } catch {
            document.presentedError = .saveFailed()
        }
    }

    /// Forgets a sticker. Copies already placed on pages stay where they are.
    func delete(_ sticker: SavedPictureStamp) async {
        do {
            try await store?.deleteSavedPictureStamp(sticker.id)
            thumbnails[sticker.id] = nil
            await load()
        } catch {
            document.presentedError = .saveFailed()
        }
    }
}
