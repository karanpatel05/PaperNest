import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// A picture inside a PDF page edited in one write: a patch over its place,
/// and the picture lifted above it to be moved; or the patch alone.
@Suite struct PictureEditStoreTests {
    private let paper = RGBAColor(red: 0.98, green: 0.96, blue: 0.9)
    private let place = CGRect(x: 100, y: 242, width: 200, height: 150)

    private func document(_ store: LibraryStore) async throws -> Page {
        let asset = try store.assets.store(Data("a PDF \(UUID())".utf8), kind: .pdf, originalFilename: "Flyer.pdf")
        let item = try await store.createItem(kind: .document, name: "Flyer", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        return try #require(try await store.pages(of: item.id).first)
    }

    @Test func editPictureWritesThePatchAndThePictureAboveIt() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        let staged = try store.assets.store(Data("picture \(UUID())".utf8), kind: .png, originalFilename: nil)
        let result = try await store.placePictureEdit(on: page.id, cover: TextCover(rect: place, color: paper),
                                                      lifted: (staged, place), expectedPage: page)
        #expect(result.page.revision == page.revision + 1, "one write")
        #expect(result.objects.count == 2)
        guard case .text(let patch) = result.objects[0].payload, case .image(let picture) = result.objects[1].payload else {
            Issue.record("a patch, then the picture"); return
        }
        #expect(patch.text.isEmpty && patch.covers == [TextCover(rect: place, color: paper)])
        #expect(picture.frame == place && picture.assetID == staged.id)
        #expect(try await store.objects(on: page.id) == result.objects, "the picture above its patch")
        _ = try await store.sweepOrphanAssets(gracePeriod: 0)
        #expect(try await store.isAssetReferenced(staged.id), "the lifted picture's bytes were swept")
    }

    @Test func removePictureWritesThePatchAlone() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        let result = try await store.placePictureEdit(on: page.id, cover: TextCover(rect: place, color: paper))
        #expect(result.objects.count == 1)
        #expect(try await store.objects(on: page.id) == result.objects)
    }

    @Test func aPatchThatCouldNotHideAnythingIsRefused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        let bad = [TextCover(rect: CGRect(x: 0, y: 0, width: 0, height: 10), color: paper),
                   TextCover(rect: CGRect(x: 5000, y: 5000, width: 10, height: 10), color: paper),
                   TextCover(rect: place, color: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.4))]
        for cover in bad {
            await #expect(throws: StoreError.invalidPlacement) { try await store.placePictureEdit(on: page.id, cover: cover) }
        }
        let pdf = try store.assets.store(Data("not a picture \(UUID())".utf8), kind: .pdf, originalFilename: nil)
        await #expect(throws: StoreError.invalidPlacement) {
            try await store.placePictureEdit(on: page.id, cover: TextCover(rect: place, color: paper), lifted: (pdf, place))
        }
        #expect(try await store.objects(on: page.id).isEmpty)
    }

    @Test func aChangedPageRefusesThePictureEdit() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        var transform = page.transform
        transform.rotation = .clockwise90
        _ = try await store.updateTransform(page.id, to: transform)
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.placePictureEdit(on: page.id, cover: TextCover(rect: place, color: paper), expectedPage: page)
        }
    }
}
