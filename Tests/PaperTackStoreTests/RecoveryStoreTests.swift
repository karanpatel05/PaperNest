import CoreGraphics
import Foundation
import SQLite3
import Testing
import PaperTackCore
@testable import PaperTackStore

/// Release checklist item 19, at the store: the library stays consistent when
/// a write fails or the app quits partway. Nothing may name a missing file,
/// and what an interrupted write leaves is swept. The real full disk (a small
/// disk image) is in `PaperTackUITests/RecoveryTests`, with import, export
/// and backup.
@Suite struct RecoveryStoreTests {
    private static let page = CGSize(width: 612, height: 792)

    // MARK: - The check itself

    /// The check covers every original, whatever names it: a page, a file
    /// item, a recording. Before, it looked only at pages. A placed image
    /// names its original inside JSON, where no foreign key reaches, so one
    /// naming nothing is caught too.
    @Test func theCheckFindsAMissingFileWhateverNamesIt() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let original = try store.assets.store(Data("%PDF-page".utf8), kind: .pdf, originalFilename: "Page.pdf")
        let document = try await store.createItem(kind: .document, name: "Lease", pages: samplePages(original, count: 1),
                                                  assets: [original])
        let file = try store.assets.store(Data("a spreadsheet".utf8), kind: .file, originalFilename: "Budget.numbers")
        _ = try await store.createFileItem(named: "Budget", asset: file, uti: "com.apple.numbers", originalFilename: "Budget.numbers")
        let recording = try await store.addRecording(Data("audio bytes".utf8), duration: 3, named: "Memo", to: document.id)
        #expect(try await store.integrityCheck().isEmpty)

        let pageID = try #require(try await store.pages(of: document.id).first).id
        let nowhere = AssetID(sha256: String(repeating: "e", count: 64))
        try await store.saveObject(PageObject(pageID: pageID, zKey: "m",
                                              payload: .image(PlacedImage(assetID: nowhere, frame: CGRect(x: 10, y: 10, width: 50, height: 50))),
                                              modifiedAt: Date()))
        for (id, kind) in [(original.id, AssetKind.pdf), (file.id, .file), (recording.assetID, .file)] {
            try FileManager.default.removeItem(at: store.assets.url(for: id, kind: kind))
        }

        let expected = [original.id, file.id, recording.assetID].map(\.sha256).sorted().map { "missing asset \($0)" }
            + ["missing asset row \(nowhere.sha256)"]
        #expect(try await store.integrityCheck() == expected)
    }

    /// A file nobody names is what an interrupted write leaves, not damage:
    /// the check passes, and the sweep takes it.
    @Test func aFileNoRowNamesIsNotAProblem() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let orphan = try store.assets.store(Data("never committed".utf8), kind: .pdf, originalFilename: "Orphan.pdf")
        #expect(try await store.integrityCheck().isEmpty)
        #expect(try await store.sweepOrphanAssets(gracePeriod: 0) == 1)
        #expect(!FileManager.default.fileExists(atPath: store.assets.url(for: orphan.id, kind: .pdf).path))
    }

    // MARK: - The debug option

    /// `-PaperTackDebugFullDisk YES` refuses as a full disk does (the same
    /// `ENOSPC`, which the store calls `.noSpace`), and only when it is on.
    /// The screens it leads to are `FullDiskUITests` (iOS).
    @Test func theFullDiskOptionRefusesAsAFullDiskDoes() throws {
        let suite = "DebugFullDisk-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try DebugFullDisk.refuseWriteIfAsked(defaults)
        defaults.set(true, forKey: DebugFullDisk.key)
        do {
            try DebugFullDisk.refuseWriteIfAsked(defaults)
            Issue.record("the option is on and nothing was refused")
        } catch {
            #expect(StoreError.isOutOfSpace(error))
            #expect(AssetFileStore.writeFailure(error, "Could not store asset") == .noSpace)
        }
    }

    // MARK: - The database full after the file is written

    /// The original is written, then the transaction that names it cannot
    /// grow the database (`SQLITE_FULL`, from SQLite's own page limit). The
    /// transaction rolls back whole, the file is left for the sweep, and the
    /// same connection takes the next write once there is room.
    @Test func aDatabaseThatFillsAfterTheFileIsWrittenLeavesNothingHalfDone() async throws {
        let dir = TempDirectory()
        let store = try LibraryStore(directory: dir.url)
        let staged = try store.assets.store(Data("%PDF-big".utf8), kind: .pdf, originalFilename: "Big.pdf")
        try await store.limitGrowth()

        // Far more rows than the pages already allocated can hold.
        let pages = (0..<400).map { _ in LibraryStore.NewPage(sourceSize: Self.page, content: .pdfPage(staged.id, index: 0)) }
        do {
            _ = try await store.createItem(kind: .document, name: "Big", pages: pages, assets: [staged])
            Issue.record("the write needed pages SQLite was not allowed to add")
        } catch {
            #expect(StoreError.isOutOfSpace(error), "\(error)")
        }
        #expect(try await store.items(in: .all).isEmpty)
        #expect(try await store.rowCount("pages") == 0)
        #expect(try await store.rowCount("assets") == 0)
        #expect(try await store.integrityCheck().isEmpty)

        #expect(try await store.sweepOrphanAssets(gracePeriod: 0) == 1)
        #expect(!FileManager.default.fileExists(atPath: store.assets.url(for: staged.id, kind: .pdf).path))

        try await store.liftGrowthLimit()
        let again = try store.assets.store(Data("%PDF-big".utf8), kind: .pdf, originalFilename: "Big.pdf")
        let item = try await store.createItem(kind: .document, name: "Big", pages: pages, assets: [again])
        #expect(try await store.pages(of: item.id).count == 400)
        #expect(try await store.integrityCheck().isEmpty)
    }

    // MARK: - An import cut off, as if the app quit

    /// Four files imported one after another, and the app gone partway.
    ///
    /// Each state a kill can leave is made as it would be: the first file
    /// committed, the second written but its transaction never run, the third
    /// half-written in staging, and the fourth in place but cut short with no
    /// row, as a power loss before its blocks reached the disk would leave it.
    /// The app comes back: the first document is whole, nothing names a
    /// missing file, the fourth imported again is written whole, and an hour
    /// on the launch sweep takes what was left.
    @Test func anImportCutOffAsIfTheAppQuitLeavesTheLibraryWhole() async throws {
        let dir = TempDirectory()
        let first = Data("%PDF-first original".utf8)
        let second = Data("%PDF-second original".utf8)
        let third = Data("%PDF-third original, cut off in staging".utf8)
        let fourth = Data("%PDF-fourth original, cut short in place".utf8)
        let secondID = AssetFileStore.assetID(for: second)
        let fourthID = AssetFileStore.assetID(for: fourth)
        let firstItem: LibraryItem
        do {
            let store = try LibraryStore(directory: dir.url)
            let staged = try store.assets.store(first, kind: .pdf, originalFilename: "First.pdf")
            firstItem = try await store.createItem(kind: .document, name: "First", pages: samplePages(staged, count: 1),
                                                   assets: [staged])
            _ = try store.assets.store(second, kind: .pdf, originalFilename: "Second.pdf")
            try third.prefix(third.count / 2).write(to: store.assets.stagingURL.appendingPathComponent(UUID().uuidString))
            let cutShort = store.assets.url(for: fourthID, kind: .pdf)
            try FileManager.default.createDirectory(at: cutShort.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fourth.prefix(fourth.count / 2).write(to: cutShort)
        }

        // The app comes back.
        let store = try LibraryStore(directory: dir.url)
        #expect(try await store.integrityCheck().isEmpty)
        #expect(try await store.items(in: .all).map(\.item.name) == ["First"])
        let firstPage = try #require(try await store.pages(of: firstItem.id).first)
        guard case .pdfPage(let firstID, _) = firstPage.content else { Issue.record("not a PDF page"); return }
        #expect(try await store.assetData(firstID).0 == first)

        // The fourth again: the cut-short file is not taken for it.
        let fourthAgain = try store.assets.store(fourth, kind: .pdf, originalFilename: "Fourth.pdf")
        try store.assets.verify(fourthAgain.id, kind: .pdf)
        _ = try await store.createItem(kind: .document, name: "Fourth", pages: samplePages(fourthAgain, count: 1),
                                       assets: [fourthAgain])

        // Within the hour an import may still be under way: nothing is taken.
        #expect(try await store.sweepOrphanAssets() == 0)
        #expect(try Self.stagingFiles(store).count == 1)

        // An hour on.
        try Self.backdateEverything(under: store.assets.rootURL, by: 2 * 3600)
        #expect(try await store.sweepOrphanAssets() == 1)
        #expect(try Self.stagingFiles(store).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.assets.url(for: secondID, kind: .pdf).path))
        #expect(try await store.assetData(firstID).0 == first)
        #expect(try await store.integrityCheck().isEmpty)

        // The second, imported again, lands as any import does.
        let secondAgain = try store.assets.store(second, kind: .pdf, originalFilename: "Second.pdf")
        _ = try await store.createItem(kind: .document, name: "Second", pages: samplePages(secondAgain, count: 1),
                                       assets: [secondAgain])
        #expect(try await store.items(in: .all).map(\.item.name).sorted() == ["First", "Fourth", "Second"])
        #expect(try await store.integrityCheck().isEmpty)
    }

    /// A library a real import was killed in (`kill -9` partway, several
    /// times over), checked as the app finds it when it comes back. Opt-in:
    /// `PAPERTACK_RECOVERY_LIBRARY` names the library. Every document's
    /// originals read back matching their checksums, nothing names a missing
    /// file, and the launch sweep (an hour on) leaves it so, with staging
    /// empty. What it found prints as a `RECOVERY` line.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PAPERTACK_RECOVERY_LIBRARY"] != nil))
    func aLibraryAKilledImportLeftIsWhole() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["PAPERTACK_RECOVERY_LIBRARY"])
        let store = try LibraryStore(directory: URL(fileURLWithPath: path, isDirectory: true))
        #expect(try await store.integrityCheck().isEmpty)
        let items = try await store.items(in: .all)
        var originals = 0
        for summary in items {
            for page in try await store.pages(of: summary.item.id) {
                switch page.content {
                case .image(let id), .pdfPage(let id, _):
                    let (data, _) = try await store.assetData(id)
                    #expect(AssetFileStore.assetID(for: data) == id, "\(summary.item.name): its original is not whole")
                    originals += 1
                case .template: break
                }
            }
        }
        let leftInStaging = try Self.stagingFiles(store).count
        let unnamed = try store.assets.allFiles().count - (try await store.rowCount("assets"))
        let swept = try await store.sweepOrphanAssets(gracePeriod: 0)
        print("RECOVERY | documents \(items.count) | originals read back \(originals) | files no row named \(unnamed) | left in staging \(leftInStaging) | swept \(swept)")
        #expect(try await store.integrityCheck().isEmpty)
        #expect(try Self.stagingFiles(store).isEmpty)
        #expect(try store.assets.allFiles().count == (try await store.rowCount("assets")))
    }

    // MARK: - Helpers

    private static func stagingFiles(_ store: LibraryStore) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: store.assets.stagingURL, includingPropertiesForKeys: nil)
    }

    private static func backdateEverything(under root: URL, by seconds: TimeInterval) throws {
        let then = Date().addingTimeInterval(-seconds)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for file in files where !file.hasDirectoryPath {
            try FileManager.default.setAttributes([.modificationDate: then], ofItemAtPath: file.path)
        }
    }
}

extension LibraryStore {
    /// SQLite's page limit set to the pages the database has: any write that
    /// needs one more fails with `SQLITE_FULL`, as on a full disk.
    func limitGrowth() throws {
        let pages = try db.query("PRAGMA page_count") { $0.int(0) }[0]
        _ = try db.query("PRAGMA max_page_count = \(pages)") { $0.int(0) }
    }

    func liftGrowthLimit() throws {
        _ = try db.query("PRAGMA max_page_count = 1073741823") { $0.int(0) }
    }

    func rowCount(_ table: String) throws -> Int {
        try db.query("SELECT count(*) FROM \(table)") { $0.int(0) }[0]
    }
}
