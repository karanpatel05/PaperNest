import CoreGraphics
import Foundation
import Testing
import PaperTackCore
import PaperTackExport
@testable import PaperTackUI

/// The export sheet's limits on readers: carried only into a PDF, needing
/// Pro as a password does, and coming out of the exporter in the file.
@MainActor @Suite struct ReaderLimitsWorkflowTests {
    private let noPrinting = DocumentPermissions(allowsCopying: true, allowsPrinting: false)

    private func options(_ format: ExportFormat, limits: DocumentPermissions) -> ExportOptions {
        ExportSheet.optionsToExport(ExportOptions(format: format), watermark: WatermarkDraft(), includesBrandMark: false,
                                    readerLimits: limits)
    }

    @Test func theLimitsGoOnlyIntoAPDF() {
        #expect(options(.pdf, limits: noPrinting).readerPermissions == noPrinting)
        for format in [ExportFormat.jpeg, .png, .heic, .txt, .docx] {
            #expect(options(format, limits: noPrinting).readerPermissions == .unrestricted, "\(format)")
        }
    }

    @Test func limitsAreAProtectedPDFLikeAPassword() {
        var pdf = ExportOptions(format: .pdf)
        pdf.includesRecognizedText = false
        #expect(ExportSheet.proFeature(for: pdf, password: "") == nil)
        #expect(ExportSheet.proFeature(for: pdf, password: "correct-horse") == .passwordExport)
        pdf.readerPermissions = noPrinting
        #expect(ExportSheet.proFeature(for: pdf, password: "") == .passwordExport)
        #expect(ExportSheet.proFeature(for: ExportOptions(format: .txt), password: "") == .textExport)
    }

    /// From the sheet's options to the file: a notebook page exported with
    /// printing switched off opens for anyone with printing off.
    @Test func aLimitedExportFromTheSheetComesOutLimited() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ReaderLimits-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let id = try await LibraryModel(session: session).createNotebook(named: "Limits", template: .lined)
        let pages = try await env.store.pages(of: id)
        var limited = options(.pdf, limits: noPrinting)
        limited.includesRecognizedText = false
        let output = try await env.exporter.export(itemName: "Limits", pages: pages, options: limited)
        defer { output.removeTemporaryFiles() }
        let document = try #require(CGPDFDocument(output.files[0] as CFURL))
        #expect(document.isEncrypted && document.isUnlocked)
        #expect(!document.allowsPrinting && document.allowsCopying)
    }
}
