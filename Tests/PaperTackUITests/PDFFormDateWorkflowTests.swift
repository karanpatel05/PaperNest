import Foundation
import Testing
import PaperTackCore
import PaperTackExport
import PaperTackTestSupport
@testable import PaperTackUI

/// Fill Form with date fields, as the sheet drives it: the form is said to
/// carry scripts the copy will not keep, a date chosen goes into the copy in
/// the form's own pattern, and the copy reopens with the date — as a plain
/// text field, its script gone with PDFKit's save.
@MainActor @Suite struct PDFFormDateWorkflowTests {
    private typealias Spec = SyntheticDocuments.FormFieldSpec

    @Test func aChosenDateGoesIntoTheCopyInTheFormsPattern() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FormDates-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let source = SyntheticDocuments.acroFormPDF(fields: [
            Spec(name: "due", script: #"AFDate_FormatEx("mm/dd/yyyy");"#),
            Spec(name: "born", value: "02-Jan-1990", script: #"AFDate_FormatEx("dd-mmm-yyyy");"#, scriptInStream: true),
            Spec(name: "customer"),
        ])
        let item = try await env.importer.importItem(.data(source, name: "Lease.pdf"))
        let form = PDFFormSession(itemID: item.id, library: session)
        await form.load()
        #expect(form.carriesScripts, "the sheet does not say the scripts will be lost")
        #expect(form.fields.first { $0.name == "due" }?.kind == .date(format: "mm/dd/yyyy"))
        #expect(form.editableNames.isSuperset(of: ["due", "born", "customer"]))
        #expect(form.values["born"] == .text("02-Jan-1990"))

        // What the row writes for a date picked: the form's own pattern.
        let format = try #require(PDFDateFormat("mm/dd/yyyy"))
        let picked = try #require(format.date(from: "11/23/2026"))
        form.values["due"] = .text(format.string(from: picked))
        #expect(form.values["due"] == .text("11/23/2026"))
        form.name = "Lease filled"
        let copy = try await form.saveCopy()

        let reopened = PDFFormSession(itemID: copy.id, library: session)
        await reopened.load()
        #expect(reopened.values["due"] == .text("11/23/2026") && reopened.values["born"] == .text("02-Jan-1990"))
        #expect(reopened.fields.first { $0.name == "due" }?.kind == .text, "the copy's script went with PDFKit's save")
        #expect(!reopened.carriesScripts)
    }

    @Test func aFormWithoutScriptsSaysNothing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FormPlain-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = LibrarySession(libraryURL: root)
        await session.bootstrap()
        let env = try #require(session.environment)
        let item = try await env.importer.importItem(.data(SyntheticDocuments.acroFormPDF(), name: "Plain.pdf"))
        let form = PDFFormSession(itemID: item.id, library: session)
        await form.load()
        #expect(form.loaded && !form.carriesScripts)
    }
}
