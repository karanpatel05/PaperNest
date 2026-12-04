#if os(macOS)
import CoreGraphics
import Darwin
import Foundation
import PDFKit
import Testing
import PaperTackCore
import PaperTackExport
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackUI

/// Release checklist item 19: a full disk during import, export and backup,
/// on a real disk that fills (`SmallDisk`, a few megabytes of HFS+ mounted
/// for the test). Each says so in words someone can act on, leaves no
/// partial file behind, and leaves the library whole: nothing names a
/// missing file (`LibraryStore.integrityCheck`). Once there is room, the same
/// work succeeds on the same library.
///
/// The store's side, without a disk image (a database that fills after the
/// file is written, and an import cut off as if the app quit), is
/// `PaperTackStoreTests/RecoveryStoreTests`. Mac only: the disk image needs
/// `hdiutil`.
@MainActor
@Suite(.serialized) struct RecoveryTests {
    // MARK: - Import

    /// A document and a kept file, each imported onto a full disk: refused as
    /// not enough space, not as a file that cannot be read, with nothing of
    /// either added and nothing left in staging. With room again, both land.
    @Test func importOnAFullDiskSaysSoAndAddsNothing() async throws { try await onSmallDisk { try await importOnAFullDiskSaysSoAndAddsNothing(on: $0) } }

    private func importOnAFullDiskSaysSoAndAddsNothing(on disk: SmallDisk) async throws {
        let store = try LibraryStore(directory: disk.root.appendingPathComponent("Library", isDirectory: true))
        let importer = DocumentImporter(store: store)
        let kept = try await importer.importItem(.data(SyntheticDocuments.textPDF(pages: ["Kept"]), name: "Kept.pdf"))
        let photo = Self.noisePNG()
        let source = try Self.looseFile(named: "Budget.numbers", bytes: 256 << 10)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }

        for room in SmallDisk.fullnesses {
            let filler = try disk.fill(leaving: room)
            await #expect(throws: ImportError.notEnoughSpace(filename: "Photo.png"), "\(room) bytes free") {
                try await importer.importItem(.data(photo, name: "Photo.png"))
            }
            await #expect(throws: ImportError.notEnoughSpace(filename: "Budget.numbers"), "\(room) bytes free") {
                try await FileItemImporter(store: store).importFile(at: source)
            }
            #expect(try await store.items(in: .all).map(\.item.id) == [kept.id])
            #expect(try await store.integrityCheck().isEmpty)
            #expect(try Self.contents(of: store.assets.rootURL.appendingPathComponent(".staging")).isEmpty,
                    "a refused write leaves nothing in staging (\(room) bytes free)")
            try FileManager.default.removeItem(at: filler)
        }

        let landed = try await importer.importItem(.data(photo, name: "Photo.png"))
        #expect(try await store.pages(of: landed.id).count == 1)
        _ = try await FileItemImporter(store: store).importFile(at: source)
        #expect(try await store.items(in: .all).count == 3)
        #expect(try await store.integrityCheck().isEmpty)
    }

    /// The import as someone does it, through the library screen's model:
    /// the alert says the disk is full, in words, and names the file.
    @Test func theImportAlertSaysTheDiskIsFull() async throws { try await onSmallDisk { try await theImportAlertSaysTheDiskIsFull(on: $0) } }

    private func theImportAlertSaysTheDiskIsFull(on disk: SmallDisk) async throws {
        let session = LibrarySession(libraryURL: disk.root.appendingPathComponent("Library", isDirectory: true))
        await session.bootstrap()
        let env = try #require(session.environment, "the library did not open")
        let model = LibraryModel(session: session)
        let source = try Self.looseFile(named: "Scan.pdf", data: SyntheticDocuments.scannedPDF(pages: 2))
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }

        let filler = try disk.fill()
        await model.importFiles([source])
        #expect(model.presentedError?.title == L10n.importErrorTitle("Scan.pdf"))
        #expect(model.presentedError?.message == L10n.importNoSpace)
        #expect(try await env.store.items(in: .all).isEmpty)
        #expect(try await env.store.integrityCheck().isEmpty)

        try FileManager.default.removeItem(at: filler)
        model.presentedError = nil
        await model.importFiles([source])
        #expect(model.presentedError == nil)
        #expect(try await env.store.items(in: .all).count == 1)
    }

    /// Restoring a backup ZIP into a library whose disk is nearly full. The
    /// files that do not fit are named in the alert as not enough space,
    /// rather than left out of the folder without a word, and the library
    /// stays whole.
    @Test func restoringABackupOntoAFullDiskSaysWhatWasLeftOut() async throws { try await onSmallDisk { try await restoringABackupOntoAFullDiskSaysWhatWasLeftOut(on: $0) } }

    private func restoringABackupOntoAFullDiskSaysWhatWasLeftOut(on disk: SmallDisk) async throws {
        let session = LibrarySession(libraryURL: disk.root.appendingPathComponent("Library", isDirectory: true))
        await session.bootstrap()
        let env = try #require(session.environment, "the library did not open")
        let model = LibraryModel(session: session)
        // The backup, brought in while there was room: two photos, each too
        // big for what is left afterwards.
        let source = try Self.looseFile(named: "Backup.zip", data: Data())
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let zip = try ZipWriter(url: source)
        try zip.addFile(named: "One.png", data: Self.noisePNG())
        try zip.addFile(named: "Two.png", data: Self.noisePNG())
        try zip.finish()
        _ = try await FileItemImporter(store: env.store).importFile(at: source)
        await model.reload()
        let archive = try #require(model.items.first { $0.item.kind == .file })

        let filler = try disk.fill(leaving: SmallDisk.fullnesses[1])
        defer { try? FileManager.default.removeItem(at: filler) }
        #expect(await model.extractArchive(archive))
        #expect(model.presentedError?.title == L10n.importErrorsTitle)
        #expect(model.presentedError?.message
                == ["One.png", "Two.png"].map { L10n.importErrorLine($0, L10n.importNoSpace) }.joined(separator: "\n"))
        #expect(try await env.store.items(in: .all).filter { $0.item.kind == .document }.isEmpty)
        #expect(try await env.store.integrityCheck().isEmpty)
    }

    // MARK: - Export

    /// Export writes into a temporary folder on a full disk. Every format
    /// fails as not enough space: none hands over a file cut short, which is
    /// what a PDF context that cannot write would otherwise leave. Nothing is
    /// left in the folder. With room again, each export succeeds and opens
    /// whole.
    @Test func exportOnAFullDiskSaysSoAndLeavesNothing() async throws { try await onSmallDisk { try await exportOnAFullDiskSaysSoAndLeavesNothing(on: $0) } }

    private func exportOnAFullDiskSaysSoAndLeavesNothing(on disk: SmallDisk) async throws {
        let (library, env, item, pages) = try await Self.libraryWithPhoto()
        defer { try? FileManager.default.removeItem(at: library) }
        let exports = disk.root.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        let exporter = Exporter(renderer: env.renderer, temporaryRoot: exports)
        let formats: [(String, ExportOptions)] = [
            ("PDF as it is", ExportOptions(format: .pdf)),
            ("PDF redrawn on A4", ExportOptions(format: .pdf, paperSize: .a4)),
            ("JPEG", ExportOptions(format: .jpeg)),
        ]

        for room in SmallDisk.fullnesses {
            let filler = try disk.fill(leaving: room)
            for (name, options) in formats {
                do {
                    // Less room than the file needs: a success could only be
                    // a file cut short.
                    let output = try await exporter.export(itemName: item.name, pages: pages, options: options)
                    Issue.record("\(name) was written onto a full disk (\(room) bytes free): \(output.totalByteCount) bytes")
                    Self.expectWhole(output, pages: pages.count, format: options.format, name)
                    output.removeTemporaryFiles()
                } catch {
                    #expect(error as? ExportError == .notEnoughSpace, "\(name), \(room) bytes free: \(error)")
                }
                #expect(try Self.contents(of: exports).isEmpty, "\(name) left files behind (\(room) bytes free)")
            }
            do {
                let output = try await exporter.exportArchive([LibraryExportEntry.document(LibraryExportItem(name: item.name, pages: pages))],
                                                              archiveName: "Backup")
                Issue.record("an archive was written onto a full disk (\(room) bytes free): \(output.totalByteCount) bytes")
                output.removeTemporaryFiles()
            } catch {
                #expect(error as? ExportError == .notEnoughSpace, "archive, \(room) bytes free: \(error)")
            }
            #expect(try Self.contents(of: exports).isEmpty, "the archive left files behind (\(room) bytes free)")
            try FileManager.default.removeItem(at: filler)
        }
        #expect(ExportSheet.message(forFailure: ExportError.notEnoughSpace) == L10n.exportNoSpace)

        for (name, options) in formats {
            let output = try await exporter.export(itemName: item.name, pages: pages, options: options)
            Self.expectWhole(output, pages: pages.count, format: options.format, name)
            output.removeTemporaryFiles()
        }
    }

    // MARK: - Backup

    /// The backup folder's disk is full. Copying the archive there fails
    /// with the disk's reason and leaves no part of it in the folder.
    @Test func aBackupCopyOntoAFullDiskLeavesNoPartialArchive() async throws { try await onSmallDisk { try await aBackupCopyOntoAFullDiskLeavesNoPartialArchive(on: $0) } }

    private func aBackupCopyOntoAFullDiskLeavesNoPartialArchive(on disk: SmallDisk) async throws {
        let folder = disk.root.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let archive = try Self.looseFile(named: "PaperTack Backup.zip", bytes: 2 << 20)
        defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }

        for room in SmallDisk.fullnesses {
            let filler = try disk.fill(leaving: room)
            do {
                let name = try AutoBackup.place(archive, in: folder)
                Issue.record("the archive was copied onto a full disk (\(room) bytes free) as \(name)")
            } catch {
                #expect(StoreError.isOutOfSpace(error), "\(room) bytes free: \(error)")
            }
            #expect(try Self.contents(of: folder).isEmpty, "part of the archive was left in the folder (\(room) bytes free)")
            try FileManager.default.removeItem(at: filler)
        }

        #expect(try AutoBackup.place(archive, in: folder) == "PaperTack Backup.zip")
    }

    /// Automatic backup into a folder on a full disk: the failure says there
    /// is not enough space, nothing is counted as written, and the next try
    /// is held off as for any failure. With room, the next one is saved.
    @Test func automaticBackupOntoAFullDiskSaysSo() async throws { try await onSmallDisk { try await automaticBackupOntoAFullDiskSaysSo(on: $0) } }

    private func automaticBackupOntoAFullDiskSaysSo(on disk: SmallDisk) async throws {
        let suite = "RecoveryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (library, env, _, _) = try await Self.libraryWithPhoto()
        defer { try? FileManager.default.removeItem(at: library) }
        let folder = disk.root.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backup = AutoBackup(defaults: defaults)
        try backup.chooseFolder(folder)

        let filler = try disk.fill(leaving: SmallDisk.fullnesses[1])
        let now = Date()
        await backup.perform(env: env, now: now)
        #expect(backup.state == .failed(L10n.autoBackupNoSpace))
        #expect(backup.written.isEmpty)
        #expect(backup.lastSuccess == nil && backup.lastFailure == now)
        #expect(try Self.contents(of: folder).isEmpty, "part of the archive was left in the folder")

        try FileManager.default.removeItem(at: filler)
        await backup.perform(env: env, now: now.addingTimeInterval(2 * 3600))
        #expect(backup.state == .idle)
        #expect(backup.written.count == 1)
        #expect(try Self.contents(of: folder).count == 1)
    }

    // MARK: - Helpers

    /// Runs `body` with a small disk of its own, then detaches it once
    /// nothing `body` left behind has a file open on it: a library session's
    /// background passes go on after the test, holding its database open.
    private func onSmallDisk(_ body: (SmallDisk) async throws -> Void) async throws {
        let disk = try SmallDisk()
        do {
            try await body(disk)
        } catch {
            await disk.detachWhenFree()
            throw error
        }
        await disk.detachWhenFree()
    }

    /// A library on the Mac's own disk holding one photo, too big to fit in
    /// the room `SmallDisk.fullnesses` leaves however it is written.
    private static func libraryWithPhoto() async throws -> (URL, AppEnvironment, PaperTackCore.LibraryItem, [Page]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackRecovery-\(UUID().uuidString)", isDirectory: true)
        let session = LibrarySession(libraryURL: url)
        await session.bootstrap()
        let env = try #require(session.environment, "the library did not open")
        let item = try await env.importer.importItem(.data(noisePNG(), name: "Photo.png"))
        return (url, env, item, try await env.store.pages(of: item.id))
    }

    /// A photo of noise, 1,000 pixels square: about 3 MB as a PNG, and still
    /// hundreds of kilobytes as a JPEG, since noise does not compress.
    private static func noisePNG(side: Int = 1000) -> Data {
        var generator = SystemRandomNumberGenerator()
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for index in pixels.indices where index % 4 != 3 { pixels[index] = UInt8.random(in: 0...255, using: &generator) }
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
        let data = NSMutableData()
        guard let image, let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)
        else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// An export that came back must be whole: a PDF that opens with every
    /// page, every image decodable.
    private static func expectWhole(_ output: ExportOutput, pages: Int, format: ExportFormat, _ name: String) {
        switch format {
        case .pdf:
            let document = output.files.first.flatMap { PDFDocument(url: $0) }
            #expect(document?.pageCount == pages, "\(name): the PDF handed over is not whole")
            // PDFKit opens a file with no trailer by repairing it, so the end
            // is read too: the trailer must have reached the file.
            let tail = output.files.first.flatMap { try? Data(contentsOf: $0).suffix(1024) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
            #expect(tail.contains("startxref") && tail.contains("%%EOF"), "\(name): the PDF ends without its trailer")
        default:
            // Several pages as images come packaged in one ZIP.
            var images = output.files
            if images.count == 1, images[0].pathExtension == "zip" {
                let unpacked = images[0].deletingPathExtension().appendingPathExtension("unpacked")
                images = (try? Data(contentsOf: output.files[0])).flatMap { try? ZipReader(data: $0).extract(to: unpacked) } ?? []
            }
            #expect(images.count == pages, "\(name): \(images.count) images for \(pages) pages")
            for file in images {
                #expect(CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } != nil,
                        "\(name): \(file.lastPathComponent) does not decode")
            }
        }
    }

    private static func looseFile(named name: String, bytes: Int) throws -> URL {
        var generator = SystemRandomNumberGenerator()
        return try looseFile(named: name, data: Data((0..<bytes).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    }

    private static func looseFile(named name: String, data: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PaperTackRecoverySource-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private static func contents(of folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
    }
}

/// A real HFS+ volume of a few megabytes, made and mounted for one test with
/// `hdiutil` (no administrator rights needed): a disk that fills without
/// filling the Mac's. Detached when the test ends, whatever happened, since
/// other work shares this Mac.
final class SmallDisk {
    let root: URL
    private let folder: URL
    private var mounted = false

    init(megabytes: Int = 16) throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PaperTackDisk-\(UUID().uuidString)", isDirectory: true)
        root = folder.appendingPathComponent("volume", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let image = folder.appendingPathComponent("disk.dmg")
        try Self.hdiutil("create", "-quiet", "-size", "\(megabytes)m", "-fs", "HFS+", "-layout", "NONE",
                         "-volname", "PaperTackRecovery", image.path)
        try Self.hdiutil("attach", "-quiet", "-nobrowse", "-noverify", "-noautoopen", "-mountpoint", root.path, image.path)
        mounted = true
    }

    deinit { detach() }

    /// Detaches once nothing on the volume is open any more. A forced detach
    /// under a library still open took the storage from under SQLite's
    /// mapped index, and the next read of it stopped the whole test run with
    /// SIGBUS (2026-12-04: a session's background recognition, writing after
    /// its test had ended). A plain detach refuses while files are open, so it
    /// is tried until it goes, and forced only after a minute.
    @MainActor func detachWhenFree() async {
        guard mounted else { return }
        for attempt in 1...120 {
            if (try? Self.hdiutil("detach", "-quiet", root.path)) != nil {
                mounted = false
                try? FileManager.default.removeItem(at: folder)
                if attempt > 1 { print("SMALLDISK | detached after \(attempt) tries") }
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        print("SMALLDISK | still in use after a minute: forced")
        detach()
    }

    func detach() {
        if mounted {
            mounted = false
            try? Self.hdiutil("detach", "-quiet", "-force", root.path)
        }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes one file until the volume refuses another byte, and returns it:
    /// removing it gives the room back. Written until `ENOSPC`, not to a
    /// size, so the volume's own bookkeeping cannot leave room over. With
    /// `leaving`, that much is then given back: room for a folder and the
    /// start of a file, not the whole of one, so a write begins and fails
    /// partway.
    @discardableResult
    func fill(leaving room: Int = 0) throws -> URL {
        let filler = root.appendingPathComponent("filler-\(UUID().uuidString)")
        let fd = open(filler.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(fd) }
        let buffer = [UInt8](repeating: 0xA5, count: 1 << 20)
        var chunk = buffer.count
        while chunk > 0 {
            let written = buffer.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, chunk) }
            if written < 0 {
                guard errno == ENOSPC else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                chunk /= 2
            }
        }
        if room > 0 {
            let size = lseek(fd, 0, SEEK_END)
            guard ftruncate(fd, max(0, size - off_t(room))) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        }
        fsync(fd)
        return filler
    }

    /// The two ways a disk is full when a write comes: not a byte free, and a
    /// little free (192 KB), so the write starts and runs out.
    static let fullnesses = [0, 192 << 10]

    private static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(domain: "hdiutil", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "hdiutil \(arguments.first ?? "") failed: \(message)"])
        }
    }
}
#endif
