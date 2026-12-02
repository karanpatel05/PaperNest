import CoreGraphics
import Foundation
import PaperTackCore
import PaperTackStore

/// The files attached inside a document's original PDFs, found for the pages
/// it has now (`PDFAttachmentReader`), and one of them written out as a file
/// of its own.
///
/// A document is not always one PDF: pages from several files can be merged,
/// moved, duplicated or deleted. Each original's own attachments are listed
/// once. A page's are listed for each page of this document that shows it,
/// under that page's number here.
public enum PDFAttachmentsInLibrary {
    public struct Listing: Equatable, Sendable {
        /// Attachments to the files first, in the order the files first
        /// appear; then those on pages, by page.
        public var attachments: [PDFAttachment]
        /// Originals whose attachments could not be read on this device: not
        /// downloaded, or not readable. Not the same as having none.
        public var unreadableSources: Int

        public init(attachments: [PDFAttachment] = [], unreadableSources: Int = 0) {
            self.attachments = attachments
            self.unreadableSources = unreadableSources
        }
    }

    public enum Failure: Error, Equatable {
        /// The original is not on this device.
        case notOnDevice
        /// The original's author does not allow its contents to be taken out.
        case notAllowed
        /// Bigger than `PDFAttachmentReader.maximumBytes`.
        case tooLarge
        /// Gone from the original, or not something that reads.
        case unreadable
    }

    /// What is attached inside the originals of `pages`, in document order.
    public static func list(in pages: [Page], store: LibraryStore) async -> Listing {
        var byAsset: [AssetID: [(page: PageID, number: Int, index: Int)]] = [:]
        var order: [AssetID] = []
        for (position, page) in pages.enumerated() {
            guard case .pdfPage(let asset, let index) = page.content else { continue }
            if byAsset[asset] == nil { order.append(asset) }
            byAsset[asset, default: []].append((page.id, position + 1, index))
        }
        guard !order.isEmpty else { return Listing() }
        var files: [(asset: AssetID, url: URL?, name: String?, available: Bool)] = []
        for asset in order {
            let record = try? await store.assetRecord(asset)
            let url = try? await store.originalURL(for: asset)
            files.append((asset, url, record?.originalFilename, record?.availability == .local))
        }
        let wanted = files, pagesByAsset = byAsset
        let named = Set(order).count > 1
        return await Task.detached(priority: .userInitiated) {
            var onFiles: [PDFAttachment] = []
            var onPages: [(number: Int, attachment: PDFAttachment)] = []
            var unreadable = 0
            for file in wanted {
                guard file.available, let url = file.url, FileManager.default.fileExists(atPath: url.path),
                      let document = CGPDFDocument(url as CFURL), document.isUnlocked else {
                    unreadable += 1
                    continue
                }
                let source = named ? file.name : nil
                let mayCopy = document.allowsCopying
                for (index, entry) in PDFAttachmentReader.embedded(in: document).enumerated() {
                    onFiles.append(attachment(entry, id: "\(file.asset.sha256)/file/\(index)", asset: file.asset,
                                              source: source, place: .file, locator: .embedded(index: index),
                                              mayCopy: mayCopy))
                }
                for shown in pagesByAsset[file.asset] ?? [] {
                    guard shown.index >= 0, let page = document.page(at: shown.index + 1) else { continue }
                    for (index, entry) in PDFAttachmentReader.onPage(page).enumerated() {
                        let made = attachment(entry, id: "\(file.asset.sha256)/page/\(shown.page.rawValue)/\(index)",
                                              asset: file.asset, source: source,
                                              place: .page(shown.page, number: shown.number),
                                              locator: .annotation(pageIndex: shown.index, index: index), mayCopy: mayCopy)
                        onPages.append((shown.number, made))
                    }
                }
            }
            let byPage = onPages.enumerated().sorted { ($0.element.number, $0.offset) < ($1.element.number, $1.offset) }
            return Listing(attachments: onFiles + byPage.map(\.element.attachment), unreadableSources: unreadable)
        }.value
    }

    /// Writes `attachment` to a new folder of its own inside `directory`,
    /// under its safe name, and returns the file. The caller removes it.
    public static func extract(_ attachment: PDFAttachment, store: LibraryStore, into directory: URL) async throws -> URL {
        guard attachment.mayCopy else { throw Failure.notAllowed }
        guard let record = try? await store.assetRecord(attachment.asset), record.availability == .local,
              let url = try? await store.originalURL(for: attachment.asset) else { throw Failure.notOnDevice }
        return try await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: url.path) else { throw Failure.notOnDevice }
            guard let document = CGPDFDocument(url as CFURL), document.isUnlocked else { throw Failure.unreadable }
            // Asked again of the file itself: the listing may be stale.
            guard document.allowsCopying else { throw Failure.notAllowed }
            let data: Data
            do {
                data = try PDFAttachmentReader.data(at: attachment.locator, in: document)
            } catch PDFAttachmentReader.Failure.tooLarge {
                throw Failure.tooLarge
            } catch {
                throw Failure.unreadable
            }
            let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(PDFAttachment.safeName(attachment.name))
            try data.write(to: file, options: .atomic)
            return file
        }.value
    }

    private static func attachment(_ entry: PDFAttachmentReader.Entry, id: String, asset: AssetID, source: String?,
                                   place: PDFAttachment.Place, locator: PDFAttachment.Locator,
                                   mayCopy: Bool) -> PDFAttachment {
        PDFAttachment(id: id, asset: asset, source: source, name: entry.name, description: entry.description,
                      size: entry.size, modified: entry.modified, mimeType: entry.mimeType, place: place,
                      locator: locator, mayCopy: mayCopy)
    }
}
