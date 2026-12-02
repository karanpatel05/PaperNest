import CoreGraphics
import Foundation
import ImageIO
import Testing
import PaperTackCore
@testable import PaperTackUI

/// Your own stickers: a lasso selection kept as a picture cut to what it
/// covers, on a clear ground and sharp at four pixels a point; placed on
/// another page at its own size, undone in one step; and forgotten without
/// taking placed copies with it.
@MainActor @Suite(.serialized) struct MyStickersTests {
    private func page(_ size: CGSize = CGSize(width: 600, height: 800)) -> Page {
        Page(id: PageID(rawValue: "p"), itemID: ItemID(rawValue: "i"), sortKey: "a", sourceSize: size,
             content: .template(.blank), createdAt: Date(), modifiedAt: Date())
    }

    @Test func aSelectionsBoundsReachItsStrokesAndStayOnThePage() throws {
        let sheet = page()
        let ink = PageObject(pageID: sheet.id, zKey: "a", payload: .ink(InkStroke(tool: .pen, color: .black, width: 4,
            points: [InkPoint(x: 100, y: 100), InkPoint(x: 200, y: 150)])), modifiedAt: Date())
        let box = PageObject(pageID: sheet.id, zKey: "b", payload: .text(TextBox(frame: CGRect(x: 150, y: 200, width: 100, height: 40),
            text: "Hi", fontSize: 18)), modifiedAt: Date())
        let bounds = try #require(DocumentModel.stickerBounds(of: [ink, box], on: sheet))
        #expect(bounds.minX < 100 && bounds.minY < 100, "the stroke's width and a margin: \(bounds)")
        #expect(bounds.maxX >= 250 && bounds.maxY >= 240, "the text box too: \(bounds)")
        let corner = PageObject(pageID: sheet.id, zKey: "c", payload: .ink(InkStroke(tool: .pen, color: .black, width: 4,
            points: [InkPoint(x: 0, y: 0), InkPoint(x: 10, y: 10)])), modifiedAt: Date())
        let atEdge = try #require(DocumentModel.stickerBounds(of: [corner], on: sheet))
        #expect(atEdge.minX == 0 && atEdge.minY == 0, "held to the page")
        #expect(DocumentModel.stickerBounds(of: [], on: sheet) == nil)
    }

    @Test func aKeptStickerGoesBackAtItsOwnSizeWithinReason() {
        let sheet = page()
        func frame(_ pixels: CGSize) -> CGRect {
            DocumentModel.savedStickerFrame(SavedPictureStamp(assetID: AssetID(sha256: "x"), kind: .png, pixelSize: pixels,
                                                              createdAt: Date()), on: sheet)
        }
        #expect(frame(CGSize(width: 400, height: 200)).size == CGSize(width: 100, height: 50), "four pixels a point")
        #expect(frame(CGSize(width: 400, height: 200)).midX == 300, "across the middle")
        #expect(frame(CGSize(width: 400, height: 200)).minY == 160, "a fifth of the way down")
        let huge = frame(CGSize(width: 8000, height: 2000))
        #expect(abs(huge.width - 360) < 0.01 && abs(huge.height - 90) < 0.01, "no wider than 60% of the page: \(huge)")
        let tall = frame(CGSize(width: 400, height: 4000))
        #expect(abs(tall.height - 320) < 0.01, "no taller than 40%: \(tall)")
        let tiny = frame(CGSize(width: 40, height: 20))
        #expect(abs(tiny.width - 48) < 0.01 && abs(tiny.height - 24) < 0.01, "at least 48 points across: \(tiny)")
    }

    @Test func aSelectionIsKeptPlacedUndoneAndForgotten() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MyStickers-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let id = try await LibraryModel(session: session).createNotebook(named: "Stickers", template: .blank)
        let model = DocumentModel(itemID: id, session: session)
        await model.load()
        let first = try #require(model.selectedPage)
        let ink = PageObject(pageID: first.id, zKey: "a", payload: .ink(InkStroke(tool: .pen,
            color: RGBAColor(red: 0.9, green: 0.1, blue: 0.1), width: 6,
            points: [InkPoint(x: 100, y: 100), InkPoint(x: 180, y: 140), InkPoint(x: 260, y: 110)])), modifiedAt: Date())
        try await env.store.saveObject(ink)
        await model.load()

        let current = try #require(model.selectedPage)
        let kept = try #require(try await model.saveSelectionAsSticker([ink.id], on: current))
        #expect(try await env.store.savedPictureStamps().map(\.id) == [kept.id])
        // Cut to the stroke, at four pixels a point, on a clear ground.
        let bounds = try #require(DocumentModel.stickerBounds(of: [ink], on: first))
        #expect(abs(kept.pixelSize.width - bounds.width * 4) <= 2 && abs(kept.pixelSize.height - bounds.height * 4) <= 2,
                "\(kept.pixelSize) for \(bounds)")
        let url = env.store.assets.url(for: kept.assetID, kind: kept.kind)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8,
                                         bytesPerRow: picture.width * 4, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        let pixels = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        #expect(pixels[3] == 0, "a corner is clear, not white paper")
        var drawn = 0
        for index in stride(from: 3, to: picture.width * picture.height * 4, by: 4) where pixels[index] > 200 { drawn += 1 }
        #expect(drawn > 100, "the stroke is in it")

        // Placed on a second page, at its own size; one undo takes it off.
        try await model.addNotebookPage(.blank, after: first.id, undoManager: nil)
        let second = try #require(model.selectedPage)
        #expect(second.id != first.id)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        #expect(try await model.placeSavedSticker(kept, on: second, undoManager: undo))
        undo.endUndoGrouping()
        let placed = try await env.store.objects(on: second.id)
        #expect(placed.count == 1)
        guard case .image(let image)? = placed.first?.payload else { Issue.record("not a placed image"); return }
        #expect(image.assetID == kept.assetID && image.frame == DocumentModel.savedStickerFrame(kept, on: second))
        undo.undo()
        for _ in 0..<40 where try await !env.store.objects(on: second.id).isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try await env.store.objects(on: second.id).isEmpty, "one undo did not take it off")

        // Forgotten, a placed copy stays where it is.
        #expect(try await model.placeSavedSticker(kept, on: second, undoManager: nil))
        let shelf = StickerShelf(document: model)
        await shelf.load()
        #expect(shelf.stickers.map(\.id) == [kept.id] && shelf.thumbnails[kept.id] != nil)
        await shelf.delete(kept)
        #expect(shelf.stickers.isEmpty)
        #expect(try await env.store.objects(on: second.id).count == 1, "the placed copy went with it")
    }
}
