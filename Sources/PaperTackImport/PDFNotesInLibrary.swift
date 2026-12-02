import CoreGraphics
import Foundation
import PaperTackCore
import PaperTackStore

/// The notes a document imported before notes were taken in at import still
/// leaves to its file: the sticky notes the file draws as icons that cannot
/// be edited. Read the way import reads them (`PDFNotesReader`), so they are
/// taken in (`LibraryStore.takeInPDFNotes`) exactly as a new import would.
public enum PDFNotesInLibrary {
    /// The notes on each of `pages` whose notes are left to its file, for the
    /// pages that have any. Each original is opened once, off the caller's
    /// thread. Pages already taken in, pages that are not a PDF's, and files
    /// that are not on this device or cannot be read are passed over.
    public static func waiting(in pages: [Page], store: LibraryStore) async -> [LibraryStore.PDFNotesFound] {
        var byAsset: [AssetID: [(page: PageID, index: Int)]] = [:]
        var order: [AssetID] = []
        for page in pages where !page.pdfNotesTakenIn {
            guard case .pdfPage(let asset, let index) = page.content else { continue }
            if byAsset[asset] == nil { order.append(asset) }
            byAsset[asset, default: []].append((page.id, index))
        }
        var files: [(asset: AssetID, url: URL, pages: [(page: PageID, index: Int)])] = []
        for asset in order {
            guard let url = try? await store.originalURL(for: asset) else { continue }
            files.append((asset, url, byAsset[asset] ?? []))
        }
        guard !files.isEmpty else { return [] }
        let wanted = files
        return await Task.detached(priority: .userInitiated) {
            var found: [LibraryStore.PDFNotesFound] = []
            for file in wanted {
                guard FileManager.default.fileExists(atPath: file.url.path),
                      let document = CGPDFDocument(file.url as CFURL), document.isUnlocked else { continue }
                for entry in file.pages {
                    guard entry.index >= 0, let page = document.page(at: entry.index + 1) else { continue }
                    let notes = PDFNotesReader.notes(on: page)
                    if !notes.isEmpty {
                        found.append(.init(pageID: entry.page, asset: file.asset, index: entry.index, notes: notes))
                    }
                }
            }
            return found
        }.value
    }
}
