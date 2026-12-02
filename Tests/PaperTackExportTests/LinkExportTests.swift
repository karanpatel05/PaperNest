import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperTackCore
import PaperTackImport
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackExport

/// Links on marks written into an exported PDF as link annotations — a GoTo
/// for a page, a URI for a web address — read back from the written file.
@Suite struct LinkExportTests {
    /// Ink from (x, y) to (x + 100, y + 40), linked to `target`.
    @discardableResult
    private func linkedInk(on page: Page, x: Double, y: Double, to target: PageLink.Target,
                           _ fixture: ExportFixture) async throws -> PageObject {
        let last = try await fixture.store.objects(on: page.id).last?.zKey
        let stroke = PageObject(pageID: page.id, zKey: try SortKey.between(last, nil), payload: .ink(InkStroke(
            tool: .pen, color: .black, width: 4, points: [InkPoint(x: x, y: y), InkPoint(x: x + 100, y: y + 40)])),
            modifiedAt: Date())
        try await fixture.store.saveObject(stroke)
        let current = try #require(try await fixture.store.page(page.id))
        return try await fixture.store.setLink(target, on: [stroke], expectedPage: current).objects[0]
    }

    private func links(on page: PDFPage?) -> [PDFAnnotation] {
        (page?.annotations ?? []).filter { $0.type == "Link" }
    }

    private func export(_ fixture: ExportFixture, _ pages: [Page], password: String? = nil) async throws -> ExportOutput {
        try await fixture.exporter.export(itemName: "Doc", pages: pages, options: ExportOptions(format: .pdf),
                                          password: password)
    }

    @Test func aPageLinkGoesToItsPageAndAnAddressOpensIt() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["One", "Two", "Three"])
        let url = URL(string: "https://example.com/reading")!
        try await linkedInk(on: pages[0], x: 100, y: 200, to: .page(pages[2].id), fixture)
        try await linkedInk(on: pages[0], x: 300, y: 500, to: .url(url), fixture)

        let output = try await export(fixture, try await fixture.store.pages(of: pages[0].itemID))
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        let found = links(on: pdf.page(at: 0))
        #expect(found.count == 2)
        let goTo = try #require(found.compactMap { $0.action as? PDFActionGoTo }.first)
        #expect(goTo.destination.page.map { pdf.index(for: $0) } == 2)
        let web = try #require(found.compactMap { $0.action as? PDFActionURL }.first)
        #expect(web.url == url)
        // Over the ink as drawn, ink width included: 612×792 points, y up.
        let goToArea = try #require(found.first { $0.action is PDFActionGoTo }).bounds
        #expect(abs(goToArea.minX - 98) < 0.5 && abs(goToArea.maxX - 202) < 0.5)
        #expect(abs(goToArea.minY - (792 - 242)) < 0.5 && abs(goToArea.maxY - (792 - 198)) < 0.5)
        // No box is drawn around a link.
        #expect(found.allSatisfy { ($0.border?.lineWidth ?? 0) == 0 })
        #expect(links(on: pdf.page(at: 1)).isEmpty)
        // The page's own words are still there.
        #expect(pdf.page(at: 0)?.string?.contains("One") == true)
    }

    /// A link to a page the file does not hold is left out, not written to
    /// lead nowhere.
    @Test func aLinkToAPageLeftOutOfTheFileIsLeftOutToo() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["One", "Two", "Three"])
        let (_, elsewhere) = try await fixture.importPDF(["Other"])
        try await linkedInk(on: pages[0], x: 100, y: 200, to: .page(pages[2].id), fixture)
        try await linkedInk(on: pages[0], x: 100, y: 400, to: .page(elsewhere[0].id), fixture)
        let first = try #require(try await fixture.store.page(pages[0].id))

        let output = try await export(fixture, [first, pages[1]])
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        #expect(links(on: pdf.page(at: 0)).isEmpty)
    }

    @Test func linksSurviveAPassword() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["One", "Two"])
        try await linkedInk(on: pages[0], x: 100, y: 200, to: .page(pages[1].id), fixture)
        let output = try await export(fixture, try await fixture.store.pages(of: pages[0].itemID), password: "open-sesame")
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        #expect(pdf.isLocked)
        #expect(pdf.unlock(withPassword: "open-sesame"))
        let goTo = try #require(links(on: pdf.page(at: 0)).compactMap { $0.action as? PDFActionGoTo }.first)
        #expect(goTo.destination.page.map { pdf.index(for: $0) } == 1)
    }

    /// On a page that is cropped and turned, the link still lies over the
    /// ink where the reader sees it.
    @Test func onATurnedCroppedPageTheLinkLiesOverTheInk() async throws {
        let fixture = try ExportFixture()
        let (_, imported) = try await fixture.importPDF(["One", "Two"])
        let transform = PageTransform(crop: NormalizedRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), rotation: .clockwise90)
        let turned = try await fixture.store.updateTransform(imported[0].id, to: transform)
        let object = try await linkedInk(on: turned, x: 150, y: 250, to: .page(imported[1].id), fixture)
        let page = try #require(try await fixture.store.page(turned.id))

        let output = try await export(fixture, [page, imported[1]])
        defer { output.removeTemporaryFiles() }
        let pdf = try #require(PDFDocument(url: output.files[0]))
        let area = try #require(links(on: pdf.page(at: 0)).first).bounds
        let height = try #require(pdf.page(at: 0)).bounds(for: .mediaBox).height
        let drawn = try #require(object.drawnSourceBounds).applying(page.geometry.sourceToPage)
        let expected = CGRect(x: drawn.minX, y: height - drawn.maxY, width: drawn.width, height: drawn.height)
        #expect(abs(area.minX - expected.minX) < 0.5 && abs(area.minY - expected.minY) < 0.5)
        #expect(abs(area.width - expected.width) < 0.5 && abs(area.height - expected.height) < 0.5)
    }

    /// The exported file, imported again, has links PaperTack's own reader
    /// follows: the round trip a person sharing a notebook makes.
    @Test func theExportedFileImportedAgainCarriesFollowableLinks() async throws {
        let fixture = try ExportFixture()
        let (_, pages) = try await fixture.importPDF(["One", "Two", "Three"])
        try await linkedInk(on: pages[0], x: 100, y: 200, to: .page(pages[2].id), fixture)
        let output = try await export(fixture, try await fixture.store.pages(of: pages[0].itemID))
        defer { output.removeTemporaryFiles() }

        let again = try await fixture.importer.importItem(.data(try Data(contentsOf: output.files[0]), name: "Again"))
        let againPages = try await fixture.store.pages(of: again.id)
        let read = try await fixture.exporter.renderer.links(on: againPages[0], in: againPages)
        #expect(read.map(\.target) == [.page(againPages[2].id)])
    }
}
