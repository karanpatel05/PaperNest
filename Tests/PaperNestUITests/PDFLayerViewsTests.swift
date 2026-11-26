import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestImport
import PaperNestRender
import PaperNestTestSupport
@testable import PaperNestUI

/// Layers chosen on screen: the page's pictures drawn from a copy showing
/// the choice under a view of their own, the original drawn for everything
/// else, the file's own choice and closing the document putting it back,
/// and a slow, older choice never overriding a newer one.
@MainActor @Suite struct PDFLayerViewsTests {
    private struct Opened {
        let session: LibrarySession
        let renderer: PageRenderer
        let page: Page
        let asset: AssetID
        let data: Data
        let root: URL
    }

    private func open() async throws -> Opened {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PDFLayerViews-\(UUID())")
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let data = SyntheticDocuments.layeredPDF(.objectStreams)
        let item = try await env.importer.importItem(.data(data, name: "Plan.pdf"))
        let page = try #require(try await env.store.pages(of: item.id).first)
        guard case .pdfPage(let asset, _) = page.content else { throw CancellationError() }
        return Opened(session: session, renderer: env.renderer, page: page, asset: asset, data: data, root: root)
    }

    /// Whether the middle of each layer's square shows its colour.
    private func shown(_ opened: Opened, view: Int) async throws -> [Bool] {
        let image = try await opened.renderer.renderThumbnail(opened.page, maxPixelSize: 300, layerView: view)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: image.width * 4, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        let row = image.height / 2
        return [(50, 0), (150, 1), (250, 2)].map { x, channel in
            let at = (row * image.width + x * image.width / 300) * 4
            let value = Int(pixels[at + channel]), others = (0..<3).filter { $0 != channel }.map { Int(pixels[at + $0]) }
            return value > 200 && others.allSatisfy { $0 < 100 }
        }
    }

    @Test func aChoiceIsDrawnUnderItsOwnViewAndTheOriginalElsewhere() async throws {
        let opened = try await open()
        defer { try? FileManager.default.removeItem(at: opened.root) }
        let views = opened.session.layerViews
        #expect(views.view(for: opened.page) == 0)
        #expect(try await shown(opened, view: 0) == [true, false, true], "as the file has it")

        let changed = await views.show(opened.asset, hiding: [0], defaults: [1], original: opened.data, renderer: opened.renderer)
        #expect(changed)
        let view = views.view(for: opened.page)
        #expect(view != 0 && views.hidden(in: opened.asset) == [0])
        #expect(try await shown(opened, view: view) == [false, true, true], "Walls hidden, Câblage shown")
        #expect(try await shown(opened, view: 0) == [true, false, true], "exports and the library draw the original")
        #expect(ThumbnailCache.Key(opened.page, pixelSize: 300, layerView: view)
                != ThumbnailCache.Key(opened.page, pixelSize: 300), "a choice is a picture of its own")

        // The file's own choice again: no copy, no view.
        await views.show(opened.asset, hiding: [1], defaults: [1], original: opened.data, renderer: opened.renderer)
        #expect(views.view(for: opened.page) == 0 && views.hidden(in: opened.asset) == nil)
        #expect(try await shown(opened, view: view) == [true, false, true], "the old view draws the original")
    }

    @Test func closingTheDocumentPutsTheFilesLayersBack() async throws {
        let opened = try await open()
        defer { try? FileManager.default.removeItem(at: opened.root) }
        let views = opened.session.layerViews
        await views.show(opened.asset, hiding: [0, 2], defaults: [1], original: opened.data, renderer: opened.renderer)
        let view = views.view(for: opened.page)
        #expect(try await shown(opened, view: view) == [false, true, false])
        views.reset([opened.asset], renderer: opened.renderer)
        #expect(views.view(for: opened.page) == 0)
        // The renderer forgets the copy as the reset's own task runs.
        var waited = 0
        while try await shown(opened, view: view) != [true, false, true], waited < 50 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        #expect(try await shown(opened, view: view) == [true, false, true])
    }

    /// Two quick switches: the older still making its copy when the newer
    /// is asked for. Whichever finishes last, the newer choice stands.
    @Test func aNewerChoiceStands() async throws {
        let opened = try await open()
        defer { try? FileManager.default.removeItem(at: opened.root) }
        let views = opened.session.layerViews
        let older = Task { await views.show(opened.asset, hiding: [0], defaults: [1], original: opened.data, renderer: opened.renderer) }
        while views.requests[opened.asset] == nil { await Task.yield() }
        await views.show(opened.asset, hiding: [2], defaults: [1], original: opened.data, renderer: opened.renderer)
        _ = await older.value
        #expect(views.hidden(in: opened.asset) == [2])
        #expect(try await shown(opened, view: views.view(for: opened.page)) == [true, true, false])
    }

    @Test func aFileWhoseLayersCannotBeChangedIsLeftAsItWas() async throws {
        let opened = try await open()
        defer { try? FileManager.default.removeItem(at: opened.root) }
        let views = opened.session.layerViews
        let changed = await views.show(opened.asset, hiding: [0], defaults: [1], original: SyntheticDocuments.textPDF(pages: ["No layers"]),
                                       renderer: opened.renderer)
        #expect(!changed && views.view(for: opened.page) == 0)
    }
}
