import CoreGraphics
import Foundation
import Testing
import PaperNestCore
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport
@testable import PaperNestImport

/// What becomes of a digital signature when a signed PDF is exported: an
/// untouched PDF handed back as it came still verifies; one written again
/// does not carry an intact signature. This pins what each path does today.
@Suite struct SignatureExportTests {
    private func statuses(_ url: URL) throws -> [PDFSignature.Status] {
        let data = try Data(contentsOf: url)
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        return PDFSignatureReader.signatures(in: document).map { PDFSignatureReader.check($0, in: [UInt8](data)).status }
    }

    @Test func onlyAnUntouchedPDFKeepsAnIntactSignature() async throws {
        let fixture = try ExportFixture()
        let item = try await fixture.importer.importItem(.data(try SyntheticSignatures.signedPDF().data, name: "Contract.pdf"))
        let pages = try await fixture.store.pages(of: item.id)

        let plain = try await fixture.exporter.export(itemName: "Contract", pages: pages, options: ExportOptions(format: .pdf))
        defer { plain.removeTemporaryFiles() }
        #expect(try statuses(plain.files[0]) == [.unconfirmed], "handed back as it came: still intact")

        var options = ExportOptions(format: .pdf)
        options.pageMarks = PageMarks(numbers: .plain)
        let numbered = try await fixture.exporter.export(itemName: "Contract", pages: pages, options: options)
        defer { numbered.removeTemporaryFiles() }
        let after = try statuses(numbered.files[0])
        #expect(!after.contains(.unconfirmed) && !after.contains(.valid), "drawn again with page numbers: \(after)")
    }
}
