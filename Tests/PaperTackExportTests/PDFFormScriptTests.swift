import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperTackCore
import PaperTackStore
import PaperTackTestSupport
@testable import PaperTackExport

/// A form's own scripts — a date field's formatting, a field's checking, a
/// total worked out — and what each way out of PaperTack keeps of them,
/// read back from the written file through Core Graphics (after the reader's
/// password where there is one). Then date fields: read from the script's
/// explicit pattern, filled as text.
@Suite struct PDFFormScriptTests {
    typealias Spec = SyntheticDocuments.FormFieldSpec
    private let due = Spec(name: "due", script: #"AFDate_FormatEx("mm/dd/yyyy");"#)
    private let born = Spec(name: "born", value: "02-Jan-1990", script: #"AFDate_FormatEx("dd-mmm-yyyy");"#, scriptInStream: true)

    /// The formatting script of the field called `name`, as another reader
    /// finds it in the form's tree: string or stream, or nil.
    private func formattingScript(of name: String, in data: Data, password: String? = nil) -> String? {
        guard let document = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init) else { return nil }
        if let password, !document.isUnlocked { _ = document.unlockWithPassword(password) }
        return withExtendedLifetime(document) {
            var form: CGPDFDictionaryRef?, fields: CGPDFArrayRef?
            guard let catalog = document.catalog, CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
                  CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return nil }
            for index in 0..<CGPDFArrayGetCount(fields) {
                var field: CGPDFDictionaryRef?, title: CGPDFStringRef?
                guard CGPDFArrayGetDictionary(fields, index, &field), let field,
                      CGPDFDictionaryGetString(field, "T", &title), let title,
                      CGPDFStringCopyTextString(title) as String? == name else { continue }
                var actions: CGPDFDictionaryRef?, format: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(field, "AA", &actions), let actions,
                      CGPDFDictionaryGetDictionary(actions, "F", &format), let format else { return nil }
                var text: CGPDFStringRef?, stream: CGPDFStreamRef?
                if CGPDFDictionaryGetString(format, "JS", &text), let text { return CGPDFStringCopyTextString(text) as String? }
                if CGPDFDictionaryGetStream(format, "JS", &stream), let stream {
                    var kind = CGPDFDataFormat.raw
                    return (CGPDFStreamCopyData(stream, &kind) as Data?).map { String(decoding: $0, as: UTF8.self) }
                }
                return nil
            }
            return nil
        }
    }

    // MARK: - What each way out keeps (facts about PDFKit, pinned)

    /// **PDFKit's save drops a form's JavaScript.** Filling any field writes
    /// the form through PDFKit, and the copy has no scripts left: its dates
    /// are no longer formatted, its totals no longer worked out.
    @Test func fillingAFormDropsItsScripts() throws {
        let source = SyntheticDocuments.acroFormPDF(fields: [due, born, .init(name: "customer")])
        #expect(formattingScript(of: "due", in: source)?.contains("AFDate_FormatEx") == true)
        #expect(formattingScript(of: "born", in: source)?.contains("dd-mmm-yyyy") == true, "a script kept as a stream")
        let filled = try PDFForm.filled(source, with: ["customer": .text("Ana")])
        #expect(formattingScript(of: "due", in: filled) == nil)
        #expect(formattingScript(of: "born", in: filled) == nil)
        #expect(!String(decoding: filled, as: UTF8.self).contains("JavaScript"))
    }

    /// The export's PDFKit rewrite of an untouched form — under a password,
    /// or with limits on readers — drops them too; the untouched export with
    /// neither hands the original back, scripts and all.
    @Test func theRewriteDropsThemAndTheOriginalKeepsThem() async throws {
        let fixture = try ExportFixture()
        let source = SyntheticDocuments.acroFormPDF(fields: [due, .init(name: "customer")])
        let item = try await fixture.importer.importItem(.data(source, name: "Lease"))
        let pages = try await fixture.store.pages(of: item.id)
        func export(password: String? = nil, limits: DocumentPermissions = .unrestricted) async throws -> Data {
            var options = ExportOptions(format: .pdf, paperSize: .original)
            options.readerPermissions = limits
            let output = try await fixture.exporter.export(itemName: "Lease", pages: pages, options: options, password: password)
            defer { output.removeTemporaryFiles() }
            return try Data(contentsOf: output.files[0])
        }
        let untouched = try await export()
        #expect(untouched == source && formattingScript(of: "due", in: untouched) != nil)

        let locked = try await export(password: "correct-horse")
        #expect(formattingScript(of: "due", in: locked, password: "correct-horse") == nil, "the password rewrite kept the script")
        let limited = try await export(limits: DocumentPermissions(allowsCopying: true, allowsPrinting: false))
        #expect(formattingScript(of: "due", in: limited) == nil, "the limits rewrite kept the script")

        // What the export sheet says: fields kept on all three, scripts lost on the rewrites.
        let plain = ExportOptions(format: .pdf, paperSize: .original)
        #expect(try await fixture.exporter.formScriptsDropped(of: pages, options: plain, password: nil) == false)
        #expect(try await fixture.exporter.formScriptsDropped(of: pages, options: plain, password: "correct-horse"))
        var limitedOptions = plain
        limitedOptions.readerPermissions = DocumentPermissions(allowsCopying: true, allowsPrinting: false)
        #expect(try await fixture.exporter.formScriptsDropped(of: pages, options: limitedOptions, password: nil))
    }

    /// A form with no scripts: nothing to lose, nothing said.
    @Test func aFormWithoutScriptsLosesNothing() async throws {
        let fixture = try ExportFixture()
        let item = try await fixture.importer.importItem(.data(SyntheticDocuments.acroFormPDF(), name: "Plain"))
        let pages = try await fixture.store.pages(of: item.id)
        #expect(try await fixture.exporter.formScriptsDropped(of: pages, options: ExportOptions(format: .pdf, paperSize: .original),
                                                              password: "correct-horse") == false)
        #expect(!PDFForm.carriesScripts(in: SyntheticDocuments.acroFormPDF()))
    }

    // MARK: - Finding scripts

    /// A tiny form, its catalog and form dictionary written as given.
    private func form(catalogExtra: String = "", formExtra: String = "", fieldExtra: String = "") -> Data {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 0 Tf 0 g)\(formExtra) >>\(catalogExtra) >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [4 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T (total) /V () /Rect [72 600 300 630] /P 3 0 R\(fieldExtra) >>",
            "<< /S /JavaScript /JS (app.alert\\(1\\);) >>",
            "<< /Names [(start) 5 0 R] >>",
        ]
        var out = Data("%PDF-1.7\n".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(out.count)
            out.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let xref = out.count
        out.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets { out.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
        out.append(Data("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return out
    }

    @Test func scriptsAreFoundWhereverAFormKeepsThem() {
        #expect(!PDFForm.carriesScripts(in: form()))
        #expect(PDFForm.carriesScripts(in: form(fieldExtra: " /AA << /C 5 0 R >>")), "a field's calculation")
        #expect(PDFForm.carriesScripts(in: form(formExtra: " /CO [4 0 R]")), "the form's calculation order")
        #expect(PDFForm.carriesScripts(in: form(catalogExtra: " /Names << /JavaScript 6 0 R >>")), "document-level scripts")
        #expect(PDFForm.carriesScripts(in: form(catalogExtra: " /OpenAction 5 0 R")), "a script run on opening")
        #expect(PDFForm.carriesScripts(in: SyntheticDocuments.acroFormPDF(fields: [due])))
        #expect(PDFForm.carriesScripts(in: SyntheticDocuments.acroFormPDF(fields: [born])), "a script kept as a stream")
    }

    // MARK: - Date fields

    @Test func aDateFieldIsKnownByItsScriptsPattern() throws {
        let fields = try PDFForm.fields(in: SyntheticDocuments.acroFormPDF(fields: [due, born, .init(name: "customer")]))
        #expect(fields.first { $0.name == "due" }.map { $0.kind == .date(format: "mm/dd/yyyy") && $0.isFillable } == true)
        #expect(fields.first { $0.name == "born" }.map { $0.kind == .date(format: "dd-mmm-yyyy") && $0.value == "02-Jan-1990" } == true)
        #expect(fields.first { $0.name == "customer" }?.kind == .text)
    }

    /// Anything less than an explicit day-month-year pattern: a plain text
    /// field, as before.
    @Test(arguments: [#"AFDate_Format(2);"#, #"AFDate_FormatEx("mm/dd/yyyy HH:MM");"#,
                      #"AFNumber_Format(2, 0, 0, 0, "$", true);"#, "not a script at all"])
    func otherScriptsLeaveATextField(_ script: String) throws {
        let fields = try PDFForm.fields(in: SyntheticDocuments.acroFormPDF(fields: [Spec(name: "x", script: script)]))
        #expect(fields.first?.kind == .text && fields.first?.isFillable == true, "\(script)")
    }

    @Test func aReadOnlyDateFieldIsNotFillable() throws {
        let fields = try PDFForm.fields(in: SyntheticDocuments.acroFormPDF(fields: [Spec(name: "due", flags: 1, script: due.script)]))
        #expect(fields.first?.kind == .date(format: "mm/dd/yyyy") && fields.first?.isFillable == false)
    }

    /// Filled as text in its pattern. The copy keeps the date and the field;
    /// its script is gone (PDFKit), so the copy's field is a text field.
    @Test func aDateFieldIsFilledAsTextAndTheCopyLosesTheScript() throws {
        let source = SyntheticDocuments.acroFormPDF(fields: [due])
        let filled = try PDFForm.filled(source, with: ["due": .text("11/23/2026")])
        let field = try #require(try PDFForm.fields(in: filled).first)
        #expect(field.value == "11/23/2026" && field.isFillable)
        #expect(field.kind == .text, "the script went with PDFKit's save")
    }

    @Test func dateFieldsUnderAParentAreKnownByTheirFullNames() throws {
        let fields = try PDFForm.fields(in: SyntheticDocuments.acroFormPDF(fields: [due], parentName: "page1"))
        #expect(fields.first?.name == "page1.due" && fields.first?.kind == .date(format: "mm/dd/yyyy"))
    }
}
