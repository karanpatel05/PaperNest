import Foundation
import Observation
import PaperTackCore
import PaperTackRender

/// The layers someone has shown or hidden in the PDFs of open documents:
/// on screen only, and only while the document is open. A page whose PDF
/// has a choice draws from a copy that shows it (`PDFLayers.showing`), under
/// a view number its renders and their cache keys carry, so a choice redraws
/// every picture of that file's pages and nothing else. Exports, prints, OCR
/// and redaction read the original as it is.
@MainActor @Observable
final class PDFLayerViews {
    private struct Choice {
        let view: Int
        let hidden: Set<Int>
    }

    private var choices: [AssetID: Choice] = [:]
    @ObservationIgnored private var lastView = 0
    /// The newest request for each file: a slower, older one that finishes
    /// after it changes nothing.
    @ObservationIgnored private(set) var requests: [AssetID: Int] = [:]

    /// The view a page's pictures draw with: 0 for the file's own layers.
    func view(for page: Page) -> Int {
        guard case .pdfPage(let asset, _) = page.content else { return 0 }
        return choices[asset]?.view ?? 0
    }

    /// The layers hidden in `asset` now, or nil when it shows them as the
    /// file has them.
    func hidden(in asset: AssetID) -> Set<Int>? { choices[asset]?.hidden }

    /// Shows `asset` with the layers in `hidden` hidden; the file's own
    /// choice (`defaults`) puts it back as it was. False when no copy could
    /// be made (the file is encrypted, or its layers could not be found in
    /// its bytes), which leaves everything as it was.
    @discardableResult
    func show(_ asset: AssetID, hiding hidden: Set<Int>, defaults: Set<Int>, original: Data,
              renderer: PageRenderer) async -> Bool {
        let request = (requests[asset] ?? 0) + 1
        requests[asset] = request
        if hidden == defaults {
            await renderer.showLayers(nil, for: asset, view: 0)
            if requests[asset] == request { choices[asset] = nil }
            return true
        }
        let copy = await Task.detached(priority: .userInitiated) { PDFLayers.showing(original, hidden: hidden) }.value
        guard requests[asset] == request else { return true }
        guard let copy else { return false }
        lastView += 1
        let view = lastView
        await renderer.showLayers(copy, for: asset, view: view)
        if requests[asset] == request { choices[asset] = Choice(view: view, hidden: hidden) }
        return true
    }

    /// The files' own layers again, for a document that is closing.
    func reset(_ assets: some Sequence<AssetID>, renderer: PageRenderer?) {
        for asset in Set(assets) where choices[asset] != nil {
            choices[asset] = nil
            requests[asset] = (requests[asset] ?? 0) + 1
            if let renderer { Task { await renderer.showLayers(nil, for: asset, view: 0) } }
        }
    }
}
