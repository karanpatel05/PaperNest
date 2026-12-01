import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestExport
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestUI

/// F1 follow-up: exporting several chosen documents as one ZIP of PDFs,
/// through the same model the selection bar drives.
@MainActor
@Suite(.serialized) struct BulkExportTests {
    let root: URL
    let libraryURL: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PaperNestBulkExport-\(UUID().uuidString)", isDirectory: true)
        libraryURL = root.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func readySession() async throws -> LibrarySession {
        let session = LibrarySession(libraryURL: libraryURL)
        await session.bootstrap()
        guard case .ready = session.state else {
            Issue.record("library did not open: \(session.state)")
            throw CancellationError()
        }
        return session
    }

    private func settle(upTo ticks: Int = 200, _ condition: () -> Bool) async throws {
        for _ in 0..<ticks where !condition() {
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    /// Entry names in stored order, which is the order they were written.
    private func entries(of archive: URL) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-Z1", archive.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    @Test func archiveHoldsOnlyTheChosenDocuments_inSelectionOrder_skippingEmptyOnes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("A.pdf")
        let b = root.appendingPathComponent("B.pdf")
        try SyntheticDocuments.textPDF(pages: ["Alpha", "Beta"]).write(to: a)
        try SyntheticDocuments.textPDF(pages: ["Gamma"]).write(to: b)
        let session = try await readySession()
        let library = LibraryModel(session: session)
        await library.importFiles([a, b])
        await library.reload()
        let env = try #require(session.environment)
        let aID = try #require(library.items.first { $0.item.name == "A" }?.id)
        let bID = try #require(library.items.first { $0.item.name == "B" }?.id)
        let empty = try await env.store.createItem(kind: .document, name: "Empty", pages: [], assets: [])
        let untouched = try await env.store.items(in: .all)

        let model = BulkExportModel(session: session)
        // Selection order, not library order, and an empty document in the middle.
        model.start([bID, empty.id, aID], archiveName: "Selected")
        try await settle { model.output != nil }
        let output = try #require(model.output, "the export never became ready")

        #expect(output.files.count == 1)
        #expect(output.files[0].lastPathComponent == "Selected.zip")
        #expect(try entries(of: output.files[0]) == ["B.pdf", "A.pdf"])

        let extracted = root.appendingPathComponent("unzipped", isDirectory: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", output.files[0].path, "-d", extracted.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        let first = try #require(PDFDocument(url: extracted.appendingPathComponent("B.pdf")))
        let second = try #require(PDFDocument(url: extracted.appendingPathComponent("A.pdf")))
        #expect(first.pageCount == 1)
        #expect(second.pageCount == 2)
        #expect(first.page(at: 0)?.string?.contains("Gamma") == true)
        #expect(second.page(at: 1)?.string?.contains("Beta") == true)

        // Exporting reads the library; it must not change it.
        #expect(try await env.store.items(in: .all) == untouched)

        let archive = output.files[0]
        model.finish()
        #expect(!FileManager.default.fileExists(atPath: archive.path))
        if case .idle = model.phase {} else { Issue.record("the sheet should return to idle after finishing") }
    }

    /// A selection with a scanned page, made again at Smallest: the archive is
    /// smaller than the original-size one the sheet made first, measured with
    /// the same writer, and holds the same entries. Back to the original size,
    /// there is nothing to compare.
    @Test func aSmallerSizeRemakesTheArchiveAndMeasuresItAgainstTheOriginal() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = root.appendingPathComponent("Scan.pdf")
        let raster = SyntheticDocuments.textImage(lines: Array(repeating: "Invoice total 1234 EUR", count: 20),
                                                  width: 1600, height: 2000)
        try SyntheticDocuments.scannedPDF(raster: raster).write(to: scan)
        let letter = root.appendingPathComponent("Letter.pdf")
        try SyntheticDocuments.textPDF(pages: ["Alpha"]).write(to: letter)
        let session = try await readySession()
        let library = LibraryModel(session: session)
        await library.importFiles([scan, letter])
        await library.reload()
        let ids = library.items.map(\.id)
        #expect(ids.count == 2)

        let model = BulkExportModel(session: session)
        model.start(ids, archiveName: "Selected")
        try await settle { model.output != nil }
        let original = try #require(model.output, "the original-size archive never became ready")
        #expect(model.preset == nil && model.comparison == nil)
        #expect(model.originalArchiveBytes == original.totalByteCount)
        let names = try entries(of: original.files[0])
        // Measured now: an output's size is read from its files, and the
        // remake removes them.
        let originalBytes = original.totalByteCount

        model.remake(at: .smallest)
        #expect(!FileManager.default.fileExists(atPath: original.files[0].path), "the last archive was left behind")
        try await settle(upTo: 400) { model.output != nil }
        let smaller = try #require(model.output, "the smaller archive never became ready")
        #expect(model.preset == .smallest)
        let comparison = try #require(model.comparison)
        #expect(comparison.original == originalBytes && comparison.now == smaller.totalByteCount)
        #expect(comparison.now < comparison.original, "Smallest made no smaller archive of a scan: \(comparison)")
        #expect(try entries(of: smaller.files[0]) == names, "an entry was dropped or renamed")

        model.remake(at: nil)
        try await settle(upTo: 400) { model.output != nil }
        #expect(model.preset == nil && model.comparison == nil)
        model.finish()
    }

    /// Changing the size while an archive is being made: the one being made
    /// is dropped, and only the last asked for is ready, with nothing left of
    /// the others.
    @Test func changingTheSizeMidwayKeepsOnlyTheLastArchive() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = root.appendingPathComponent("Scan.pdf")
        try SyntheticDocuments.scannedPDF(pages: 3).write(to: scan)
        let session = try await readySession()
        let library = LibraryModel(session: session)
        await library.importFiles([scan])
        await library.reload()
        let ids = library.items.map(\.id)
        let model = BulkExportModel(session: session)
        model.start(ids, archiveName: "Quick")
        model.remake(at: .light)
        model.remake(at: .strong)
        try await settle(upTo: 400) { model.output != nil }
        let output = try #require(model.output)
        #expect(model.preset == .strong)
        // Wait for the dropped runs to finish and clean up after themselves.
        try await Task.sleep(for: .seconds(2))
        if case .ready(let still) = model.phase {
            #expect(still.files == output.files, "an older run replaced the last one")
        } else {
            Issue.record("no longer ready: an older run changed the phase")
        }
        #expect(FileManager.default.fileExists(atPath: output.files[0].path), "an older run removed the last archive")
        model.finish()
        #expect(!FileManager.default.fileExists(atPath: output.directory.path))
    }

    @Test func filesGoInAsThemselvesAndDocumentsAsPDFs() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let letter = root.appendingPathComponent("Letter.pdf")
        try SyntheticDocuments.textPDF(pages: ["Alpha"]).write(to: letter)
        let notes = root.appendingPathComponent("Notes.dat")
        let noteBytes = Data("plain text, kept exactly\n".utf8)
        try noteBytes.write(to: notes)

        let session = try await readySession()
        let library = LibraryModel(session: session)
        await library.importFiles([letter, notes])
        await library.reload()
        let env = try #require(session.environment)
        let document = try #require(library.items.first { $0.item.kind == .document })
        let file = try #require(library.items.first { $0.item.kind == .file })

        let model = BulkExportModel(session: session)
        model.start([file.id, document.id], archiveName: "Mixed")
        try await settle { model.output != nil }
        let output = try #require(model.output)
        defer { model.finish() }

        // Selection order, and the file keeps its own name and extension.
        #expect(try entries(of: output.files[0]) == ["Notes.dat", "Letter.pdf"])

        let extracted = root.appendingPathComponent("mixed", isDirectory: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", output.files[0].path, "-d", extracted.path]
        try unzip.run()
        unzip.waitUntilExit()
        // The file is byte-for-byte what was imported: not re-encoded.
        let restored = try Data(contentsOf: extracted.appendingPathComponent("Notes.dat"))
        #expect(restored == noteBytes)
        let pdf = try #require(PDFDocument(url: extracted.appendingPathComponent("Letter.pdf")))
        #expect(pdf.pageCount == 1)
        #expect(pdf.page(at: 0)?.string?.contains("Alpha") == true)
        #expect(try await env.store.items(in: .all).count == 2, "exporting must not change the library")
    }

    @Test func anArchiveOfOnlyFilesIsStillProduced() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let notes = root.appendingPathComponent("Only.dat")
        try Data("just a file".utf8).write(to: notes)
        let session = try await readySession()
        let library = LibraryModel(session: session)
        await library.importFiles([notes])
        await library.reload()
        let file = try #require(library.items.first)

        let model = BulkExportModel(session: session)
        model.start([file.id], archiveName: "Files")
        try await settle { model.output != nil }
        let output = try #require(model.output, "a selection with no pages at all should still archive")
        defer { model.finish() }
        #expect(try entries(of: output.files[0]) == ["Only.dat"])
    }

    /// The Settings backup is the one place that promises "everything".
    @Test func theLibraryBackupIncludesFilesNotJustDocuments() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let letter = root.appendingPathComponent("Letter.pdf")
        try SyntheticDocuments.textPDF(pages: ["Alpha"]).write(to: letter)
        let notes = root.appendingPathComponent("Receipt.dat")
        try Data("a receipt".utf8).write(to: notes)
        let session = try await readySession()
        let library = LibraryModel(session: session)
        await library.importFiles([letter, notes])
        await library.reload()

        let settings = SettingsModel(session: session)
        settings.startBackup()
        try await settle {
            if case .ready = settings.backup { return true } else { return false }
        }
        guard case .ready(let output) = settings.backup else {
            Issue.record("the backup never became ready: \(settings.backup)")
            return
        }
        defer { settings.finishBackup() }
        let names = try entries(of: output.files[0]).sorted()
        #expect(names == ["Letter.pdf", "Receipt.dat"], "a backup must carry files too, got \(names)")
    }

    @Test func cancellingKeepsTheLibraryIdleAndLeavesNoArchiveBehind() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Long.pdf")
        try SyntheticDocuments.textPDF(pages: (1...12).map { "Page \($0)" }).write(to: file)
        let session = try await readySession()
        let library = LibraryModel(session: session)
        await library.importFiles([file])
        await library.reload()
        let id = try #require(library.items.first?.id)
        let env = try #require(session.environment)

        // Other tests export into the same temporary folder at the same time,
        // so only this export's leftovers count: folders that appear while it
        // runs and hold its archive.
        let temporary = env.exporter.temporaryRoot
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: temporary.path))
        let model = BulkExportModel(session: session)
        model.start([id], archiveName: "Cancelled")
        model.cancel()
        if case .idle = model.phase {} else { Issue.record("cancel must return the sheet to idle at once") }
        // A late finish must not resurrect a ready state or leave a file.
        // A 12-page export takes well under this, so the wait is generous.
        try await settle(upTo: 40) { false }
        if case .ready = model.phase { Issue.record("a cancelled export must not become ready") }
        let appeared = try FileManager.default.contentsOfDirectory(atPath: temporary.path)
            .filter { $0.hasPrefix("PaperNestExport-") && !before.contains($0) }
        let leftovers = appeared.filter { folder in
            let files = (try? FileManager.default.contentsOfDirectory(atPath: temporary.appendingPathComponent(folder).path)) ?? []
            return files.contains { $0.hasPrefix("Cancelled") }
        }
        #expect(leftovers.isEmpty, "the cancelled export left its archive behind in \(leftovers)")
    }

    @Test func anEmptySelectionAndEmptyDocumentsNeverProduceAnArchive() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try await readySession()
        let env = try #require(session.environment)
        let empty = try await env.store.createItem(kind: .document, name: "Empty", pages: [], assets: [])

        let model = BulkExportModel(session: session)
        model.start([], archiveName: "Nothing")
        if case .idle = model.phase {} else { Issue.record("an empty selection must not start an export") }

        model.start([empty.id], archiveName: "Nothing")
        try await settle { if case .failed = model.phase { return true } else { return false } }
        if case .failed = model.phase {} else { Issue.record("a page-less selection must fail, not write an empty archive") }
        #expect(model.output == nil)
    }
}
