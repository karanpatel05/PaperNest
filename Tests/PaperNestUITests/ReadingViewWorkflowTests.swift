import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestRender
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// The reading view's text, read through the real renderer: each page's words
/// reflowed, a page that cannot be read told apart from a page with no words,
/// and a notebook's typed text shown.
@MainActor @Suite struct ReadingViewWorkflowTests {
    private func library() throws -> (URL, LibraryStore) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaperNestReading-\(UUID().uuidString)", isDirectory: true)
        return (url, try LibraryStore(directory: url))
    }

    @Test func eachPagesWordsAreReflowedStartingAnywhere() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await DocumentImporter(store: store)
            .importItem(.data(SyntheticDocuments.textPDF(pages: ["First page alpha", "Second page beta", "Third page gamma"]),
                              name: "Report"))
        let pages = try await store.pages(of: item.id)
        let reading = ReadingViewModel(pages: pages)
        #expect(reading.text(of: pages[0]) == .loading)

        await reading.load(with: PageRenderer(store: store), startingAt: pages[1].id, includingHandwriting: false)

        for (page, words) in zip(pages, ["First page alpha", "Second page beta", "Third page gamma"]) {
            guard case .blocks(let blocks) = reading.text(of: page) else {
                Issue.record("page not read: \(reading.text(of: page))"); continue
            }
            #expect(blocks.map(\.text).joined(separator: " ").contains(words))
        }
    }

    /// An original that is not on this device is "could not be read", not
    /// "no text": the reader is told why the page is empty.
    @Test func aPageWhoseOriginalIsMissingIsUnreadableNotEmpty() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try await DocumentImporter(store: store)
            .importItem(.data(SyntheticDocuments.textPDF(pages: ["Words here"]), name: "Report"))
        let pages = try await store.pages(of: item.id)
        guard case .pdfPage(let asset, _) = pages[0].content else { Issue.record("not a PDF page"); return }
        try FileManager.default.removeItem(at: try await store.originalURL(for: asset))

        let reading = ReadingViewModel(pages: pages)
        await reading.load(with: PageRenderer(store: store), startingAt: nil, includingHandwriting: false)
        #expect(reading.text(of: pages[0]) == .unreadable)
    }

    @Test func aNotebooksTypedTextIsShownAndABlankPageHasNone() async throws {
        let (url, store) = try library()
        defer { try? FileManager.default.removeItem(at: url) }
        let blank = LibraryStore.NewPage(sourceSize: CGSize(width: 600, height: 800), content: .template(.blank))
        let item = try await store.createItem(kind: .notebook, name: "Journal", pages: [blank, blank], assets: [])
        let pages = try await store.pages(of: item.id)
        _ = try await store.placeText("Typed words on the page", on: pages[0].id,
                                      frame: CGRect(x: 60, y: 100, width: 400, height: 40),
                                      fontSize: 18, color: .black, alignment: .leading)

        let reading = ReadingViewModel(pages: pages)
        await reading.load(with: PageRenderer(store: store), startingAt: nil, includingHandwriting: true)
        #expect(reading.text(of: pages[0]) == .blocks([.paragraph("Typed words on the page")]))
        #expect(reading.text(of: pages[1]) == .blocks([]))
    }
}
