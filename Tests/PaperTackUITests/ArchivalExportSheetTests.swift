import Foundation
import Testing
import PaperTackCore
import PaperTackExport
@testable import PaperTackUI

/// The export sheet's archival switch: carried only into a PDF, taking the
/// limits and comments off what it hands the exporter, needing Pro as the
/// searchable text does, and each refusal said in words of its own.
@MainActor @Suite struct ArchivalExportSheetTests {
    private let noPrinting = DocumentPermissions(allowsCopying: true, allowsPrinting: false)

    private func toExport(_ format: ExportFormat, _ change: (inout ExportOptions) -> Void = { _ in }) -> ExportOptions {
        var options = ExportOptions(format: format)
        options.archival = true
        change(&options)
        return ExportSheet.optionsToExport(options, watermark: WatermarkDraft(), includesBrandMark: false,
                                           readerLimits: noPrinting)
    }

    @Test func anArchivalPDFCarriesNoLimitsOrComments() {
        let pdf = toExport(.pdf) { $0.includesComments = true }
        #expect(pdf.archival)
        #expect(pdf.readerPermissions == .unrestricted, "limits switched on before archival are not carried")
        #expect(!pdf.includesComments)
        var ordinary = ExportOptions(format: .pdf)
        ordinary.includesComments = true
        let kept = ExportSheet.optionsToExport(ordinary, watermark: WatermarkDraft(), includesBrandMark: false,
                                               readerLimits: noPrinting)
        #expect(!kept.archival && kept.includesComments && kept.readerPermissions == noPrinting, "an ordinary PDF keeps both")
    }

    @Test func onlyAPDFIsArchival() {
        for format in [ExportFormat.jpeg, .png, .heic, .txt, .docx] {
            #expect(!toExport(format).archival, "\(format)")
        }
    }

    @Test func anArchivalPDFNeedsWhatSearchableTextNeeds() {
        var pdf = ExportOptions(format: .pdf)
        pdf.includesRecognizedText = false
        #expect(ExportSheet.proFeature(for: pdf, password: "") == nil)
        pdf.archival = true
        #expect(ExportSheet.proFeature(for: pdf, password: "") == .textExport)
        #expect(ExportSheet.proFeature(for: pdf, password: "left in the field") == .textExport,
                "a password left typed is not used, so it is not what is asked for")
    }

    @Test func eachRefusalIsSaidInItsOwnWords() {
        let failed = ExportSheet.message(for: .writeFailed)
        let refusals = [ExportError.archivalNotPossible, .archivalCheckFailed].map(ExportSheet.message(for:))
        #expect(Set(refusals).count == 2 && !refusals.contains(failed) && !refusals.contains(""))
    }
}
