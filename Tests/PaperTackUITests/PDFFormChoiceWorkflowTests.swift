import Foundation
import Testing
import PaperTackCore
import PaperTackExport
import PaperTackTestSupport
@testable import PaperTackUI

/// Fill Form with radio buttons and dropdowns, as the sheet drives it: the
/// group and the dropdown are offered with their options, the choices go into
/// a new copy as fields, a dropdown holding typed words is left as it was,
/// and the copy reopens with the choices made.
@MainActor @Suite struct PDFFormChoiceWorkflowTests {
    private typealias Spec = SyntheticDocuments.FormFieldSpec

    @Test func choicesGoIntoTheCopyAndReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FormChoices-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let source = SyntheticDocuments.acroFormPDF(fields: [
            Spec(type: "Btn", name: "plan", value: "Basic", flags: 49_152, options: ["Basic", "Premium"]),
            Spec(type: "Ch", name: "region", value: "Ontario", flags: 131_072, options: ["Ontario", "Québec", "São Paulo"]),
            Spec(type: "Ch", name: "city", value: "Typed town", flags: 131_072 | 262_144, options: ["Lyon", "Nice"]),
            Spec(name: "customer"),
        ])
        let item = try await env.importer.importItem(.data(source, name: "Choices.pdf"))
        let form = PDFFormSession(itemID: item.id, library: session)
        await form.load()
        #expect(form.fields.map(\.name) == ["plan", "region", "city", "customer"], "a radio group is listed once")
        #expect(form.editableNames == ["plan", "region", "city", "customer"])
        #expect(form.values["plan"] == .choice("Basic") && form.values["region"] == .choice("Ontario"))
        #expect(form.values["city"] == .choice("Typed town"))

        form.values["plan"] = .choice("Premium")
        form.values["region"] = .choice("Québec")
        #expect(form.changedValues == ["plan": .choice("Premium"), "region": .choice("Québec")],
                "the typed words in city are not asked to be written again")
        form.name = "Chosen"
        let copy = try await form.saveCopy()

        let originalPage = try #require(try await env.store.pages(of: item.id).first)
        #expect(try await env.store.assetData(try #require(originalPage.content.assetID)).0 == source, "the original is untouched")
        let pages = try await env.store.pages(of: copy.id)
        let output = try await env.exporter.export(itemName: copy.name, pages: pages, options: ExportOptions(includesRecognizedText: false))
        defer { output.removeTemporaryFiles() }
        let fields = try PDFForm.fields(in: try Data(contentsOf: #require(output.files.first)))
        #expect(fields.filter { $0.name == "plan" }.allSatisfy { $0.value == "Premium" && $0.isFillable }, "\(fields)")
        #expect(fields.first { $0.name == "region" }.map { $0.value == "Québec" && $0.isFillable } == true)
        #expect(fields.first { $0.name == "city" }?.value == "Typed town")

        let reopened = PDFFormSession(itemID: copy.id, library: session)
        await reopened.load()
        #expect(reopened.values["plan"] == .choice("Premium") && reopened.values["region"] == .choice("Québec"))
    }

    /// A choice the form does not offer is refused, and the draft is kept.
    @Test func aChoiceTheFormDoesNotOfferIsRefusedAndTheDraftKept() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FormChoiceRefusal-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let source = SyntheticDocuments.acroFormPDF(fields: [
            Spec(type: "Ch", name: "region", value: "Ontario", flags: 131_072, options: ["Ontario", "Québec"]),
        ])
        let item = try await env.importer.importItem(.data(source, name: "Choices.pdf"))
        let form = PDFFormSession(itemID: item.id, library: session)
        await form.load()
        form.values["region"] = .choice("Mars")
        await #expect(throws: FormError.notAnOption("region")) { _ = try await form.saveCopy() }
        #expect(form.values["region"] == .choice("Mars"))
        #expect(try await env.store.items(in: .all).count == 1, "no copy was made")
    }
}
