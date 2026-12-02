import CoreGraphics
import Foundation
import Testing
import PaperTackCore
@testable import PaperTackStore

/// The replacement for a PDF's own words written with its patches: one write,
/// on top of the page, refused whole when anything about it could not be
/// drawn or the page changed under it.
@Suite struct TextEditStoreTests {
    private let paper = RGBAColor(red: 0.98, green: 0.96, blue: 0.9)

    private func document(_ store: LibraryStore) async throws -> Page {
        let asset = try store.assets.store(Data("a PDF \(UUID())".utf8), kind: .pdf, originalFilename: "Letter.pdf")
        let item = try await store.createItem(kind: .document, name: "Letter", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        return try #require(try await store.pages(of: item.id).first)
    }

    private func edit(_ text: String = "Total: $45", covers: [TextCover]? = nil) -> TextBox {
        TextBox(frame: CGRect(x: 100, y: 200, width: 140, height: 20), text: text, fontSize: 12,
                color: RGBAColor(red: 0.1, green: 0.1, blue: 0.1), fontFamily: .serif,
                covers: covers ?? [TextCover(rect: CGRect(x: 99, y: 201, width: 122, height: 16), color: paper)])
    }

    @Test func theEditIsWrittenWithItsPatchesInOneWrite() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        let result = try await store.placeTextEdit(edit(), on: page.id, expectedPage: page)
        #expect(result.page.revision == page.revision + 1)
        guard case .text(let box) = result.object.payload else { Issue.record("not a text box"); return }
        #expect(box == edit())
        #expect(try await store.objects(on: page.id) == [result.object])
        // Kept on disk the moment the call returns, and found by search as typed text.
        let reopened = try LibraryStore(directory: dir.url)
        #expect(try await reopened.objects(on: page.id) == [result.object])
    }

    @Test func anEditGoesOnTopOfWhatThePageHolds() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        try await store.saveObject(PageObject(pageID: page.id, zKey: "m", payload: .ink(InkStroke(
            tool: .pen, color: .black, width: 2, points: [InkPoint(x: 1, y: 1), InkPoint(x: 5, y: 5)])), modifiedAt: Date()))
        let current = try #require(try await store.page(page.id))
        let result = try await store.placeTextEdit(edit(), on: page.id, expectedPage: current)
        #expect(try await store.objects(on: page.id).last == result.object)
    }

    @Test func anEditThatCouldNotBeDrawnIsRefused() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        var bad: [TextBox] = []
        bad.append(edit("   \n"))
        bad.append(edit(covers: []))
        var noCovers = edit(); noCovers.covers = nil; bad.append(noCovers)
        bad.append(edit(covers: [TextCover(rect: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10), color: paper)]))
        bad.append(edit(covers: [TextCover(rect: CGRect(x: 0, y: 0, width: 0, height: 10), color: paper)]))
        bad.append(edit(covers: [TextCover(rect: CGRect(x: 5000, y: 5000, width: 10, height: 10), color: paper)]))
        bad.append(edit(covers: [TextCover(rect: CGRect(x: 0, y: 0, width: 10, height: 10),
                                           color: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.5))]))
        bad.append(edit(covers: Array(repeating: TextCover(rect: CGRect(x: 0, y: 0, width: 10, height: 10), color: paper),
                                      count: LibraryStore.maximumTextCovers + 1)))
        var tiny = edit(); tiny.fontSize = 0; bad.append(tiny)
        var flat = edit(); flat.frame.size.height = 0; bad.append(flat)
        for box in bad {
            await #expect(throws: StoreError.invalidPlacement) { try await store.placeTextEdit(box, on: page.id) }
        }
        #expect(try await store.objects(on: page.id).isEmpty)
        #expect(try await store.page(page.id) == page)
    }

    /// Retyping the replacement in the editor keeps its patches: losing them
    /// would bring the old words back under the new ones.
    @Test func retypingAnEditKeepsItsPatches() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        let placed = try await store.placeTextEdit(edit(), on: page.id, expectedPage: page)
        let (_, updated) = try await store.updateText(placed.object, text: "Total: $50",
                                                      frame: CGRect(x: 100, y: 200, width: 160, height: 20),
                                                      fontSize: 13, color: .black, alignment: .leading)
        guard case .text(let box) = updated.payload else { Issue.record("not a text box"); return }
        #expect(box.text == "Total: $50")
        #expect(box.covers == edit().covers)
    }

    @Test func aPageChangedSinceTheSelectionRefusesTheEdit() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let page = try await document(store)
        var transform = page.transform
        transform.rotation = .clockwise90
        _ = try await store.updateTransform(page.id, to: transform)
        await #expect(throws: StoreError.pageObjectsChanged) {
            try await store.placeTextEdit(edit(), on: page.id, expectedPage: page)
        }
        #expect(try await store.objects(on: page.id).isEmpty)
    }
}
