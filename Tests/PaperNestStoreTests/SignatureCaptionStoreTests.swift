import CoreGraphics
import Foundation
import Testing
import PaperNestCore
@testable import PaperNestStore

/// A printed name and a date placed with a signature: typed text boxes under
/// it, in the same write as the ink, in source space on a cropped page, and
/// refused (with nothing written) on a turned page.
@Suite struct SignatureCaptionStoreTests {
    private let signature = SavedSignature(name: "Ana Ruiz", strokes: [
        InkStroke(tool: .pen, color: .black, width: 0.02, points: [InkPoint(x: 0, y: 0.3), InkPoint(x: 1, y: 0)]),
    ])
    private let target = NormalizedRect(x: 0.5, y: 0.6, width: 0.3, height: 0.1)

    private func page(_ store: LibraryStore, transform: PageTransform = .identity) async throws -> Page {
        let item = try await store.createItem(kind: .notebook, name: "Lease", pages: [
            .init(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank), transform: transform),
        ], assets: [])
        return try #require(try await store.pages(of: item.id).first)
    }

    private func texts(_ objects: [PageObject]) -> [TextBox] {
        objects.compactMap { if case .text(let box) = $0.payload { box } else { nil } }
    }

    @Test func captionsArePlacedUnderTheSignatureInTheSameWrite() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let blank = try await page(store)
        let (after, placed) = try await store.placeSignature(signature, on: blank, target: target,
                                                             captions: [" Ana Ruiz ", "November 24, 2026"])
        #expect(after.revision == blank.revision + 1, "one write")
        let boxes = texts(placed)
        #expect(boxes.map(\.text) == ["Ana Ruiz", "November 24, 2026"])
        #expect(placed.count == 3)
        let ink = target.denormalized(in: CGSize(width: 600, height: 800))
        #expect(boxes.allSatisfy { $0.frame.minY >= ink.maxY && $0.frame.minX == ink.minX }, "\(boxes.map(\.frame))")
        #expect(try await store.objects(on: blank.id).count == 3)
    }

    /// Cropped: the boxes are in the page's source, moved by the crop.
    @Test func onACroppedPageTheBoxesAreInSourceSpace() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let cropped = try await page(store, transform: PageTransform(crop: NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
        let (_, placed) = try await store.placeSignature(signature, on: cropped, target: target, captions: ["Ana Ruiz"])
        let box = try #require(texts(placed).first)
        // The cropped page is 300 × 400 from (150, 200): the signature box is
        // (150, 240)–(240, 280) on it, so the name starts at x 150 + 150.
        #expect(abs(box.frame.minX - 300) < 0.001, "\(box.frame)")
        #expect(box.frame.minY >= 200 + 280, "\(box.frame)")
    }

    @Test func onATurnedPageCaptionsAreRefusedAndNothingIsWritten() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let turned = try await page(store, transform: PageTransform(rotation: .clockwise90))
        await #expect(throws: StoreError.invalidPlacement) {
            _ = try await store.placeSignature(signature, on: turned, target: target, captions: ["Ana Ruiz"])
        }
        #expect(try await store.objects(on: turned.id).isEmpty)
        // Without captions a turned page takes the signature as before.
        _ = try await store.placeSignature(signature, on: turned, target: target)
        #expect(try await store.objects(on: turned.id).count == 1)
    }

    @Test func anEmptyCaptionIsRefused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let blank = try await page(store)
        await #expect(throws: StoreError.invalidPlacement) {
            _ = try await store.placeSignature(signature, on: blank, target: target, captions: ["  "])
        }
        #expect(try await store.objects(on: blank.id).isEmpty)
    }
}
