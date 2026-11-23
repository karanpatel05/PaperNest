import CoreGraphics
import Foundation
import PDFKit
import Testing
import PaperNestCore
import PaperNestRender
import PaperNestStore
import PaperNestTestSupport
@testable import PaperNestExport

/// Radio buttons and dropdowns, filled and read back from the written file
/// through Core Graphics: the value another reader stores, each button's
/// on or off state and its look, the text a dropdown now draws, accents in
/// the options, fields under a parent, and what is refused. Shapes this does
/// not fill are kept as they were and said to be unfillable.
@Suite struct PDFFormChoiceTests {
    typealias Spec = SyntheticDocuments.FormFieldSpec
    /// Radio flag 32768 with no-toggle-to-off 16384, as Acrobat writes a group.
    private let radio = Spec(type: "Btn", name: "plan", value: "Basic", flags: 49_152, options: ["Basic", "Premium", "Québec"])
    /// A dropdown: combo flag 131072.
    private let dropdown = Spec(type: "Ch", name: "region", value: "Ontario", flags: 131_072,
                                options: ["Ontario", "Québec", "São Paulo"])
    /// A list box choosing one.
    private let list = Spec(type: "Ch", name: "color", value: "Red", options: ["Red", "Green", "Blue"])

    // MARK: - Reading the written file as another reader would

    /// What another reader stores for a field: its value as text or as a
    /// name, a radio group's buttons, and its normal look's operators.
    private struct Snapshot {
        var text: String?
        var name: String?
        var buttons: [(left: Int, state: String, looks: Set<String>)]
        var look: String
    }

    /// The terminal field called `name`, found by walking the form's tree with
    /// full dotted names and read while its document is alive: a dictionary
    /// outlives nothing, so nothing points into a document after it is gone.
    private func field(_ name: String, in data: Data, password: String? = nil) -> Snapshot? {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return nil }
        if let password, !document.isUnlocked { _ = document.unlockWithPassword(password) }
        return withExtendedLifetime(document) { () -> Snapshot? in
            guard let catalog = document.catalog else { return nil }
            var form: CGPDFDictionaryRef?, fields: CGPDFArrayRef?
            guard CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
                  CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return nil }
            func find(_ array: CGPDFArrayRef, prefix: String) -> CGPDFDictionaryRef? {
                for index in 0..<CGPDFArrayGetCount(array) {
                    var field: CGPDFDictionaryRef?
                    guard CGPDFArrayGetDictionary(array, index, &field), let field else { continue }
                    var title: CGPDFStringRef?
                    let part = CGPDFDictionaryGetString(field, "T", &title)
                        ? title.flatMap { CGPDFStringCopyTextString($0) } as String? : nil
                    let full = part.map { prefix.isEmpty ? $0 : "\(prefix).\($0)" } ?? prefix
                    if full == name, part != nil { return field }
                    var kids: CGPDFArrayRef?
                    if part != nil, CGPDFDictionaryGetArray(field, "Kids", &kids), let kids, let found = find(kids, prefix: full) {
                        return found
                    }
                }
                return nil
            }
            guard let found = find(fields, prefix: "") else { return nil }
            return Snapshot(text: text(found, "V"), name: self.name(found, "V"), buttons: buttons(of: found), look: look(of: found))
        }
    }

    private func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<Int8>?
        guard CGPDFDictionaryGetName(dictionary, key, &value), let value else { return nil }
        return String(cString: value)
    }

    private func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &value), let value else { return nil }
        return CGPDFStringCopyTextString(value) as String?
    }

    /// A radio group's buttons: where each sits, its `/AS`, and the states its
    /// normal look has.
    private func buttons(of field: CGPDFDictionaryRef) -> [(left: Int, state: String, looks: Set<String>)] {
        var kids: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(field, "Kids", &kids), let kids else { return [] }
        return (0..<CGPDFArrayGetCount(kids)).compactMap { index in
            var kid: CGPDFDictionaryRef?, rect: CGPDFArrayRef?, appearance: CGPDFDictionaryRef?, normal: CGPDFDictionaryRef?
            var left: CGPDFReal = 0
            guard CGPDFArrayGetDictionary(kids, index, &kid), let kid,
                  CGPDFDictionaryGetArray(kid, "Rect", &rect), let rect, CGPDFArrayGetNumber(rect, 0, &left) else { return nil }
            var looks = Set<String>()
            if CGPDFDictionaryGetDictionary(kid, "AP", &appearance), let appearance,
               CGPDFDictionaryGetDictionary(appearance, "N", &normal), let normal {
                CGPDFDictionaryApplyBlock(normal, { key, _, _ in looks.insert(String(cString: key)); return true }, nil)
            }
            return (Int(left.rounded()), name(kid, "AS") ?? "", looks)
        }.sorted { $0.left < $1.left }
    }

    /// The drawing operators of the widget's normal look, decompressed.
    private func look(of widget: CGPDFDictionaryRef) -> String {
        var appearance: CGPDFDictionaryRef?, stream: CGPDFStreamRef?
        guard CGPDFDictionaryGetDictionary(widget, "AP", &appearance), let appearance,
              CGPDFDictionaryGetStream(appearance, "N", &stream), let stream else { return "" }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format) else { return "" }
        return String(decoding: data as Data, as: UTF8.self)
    }

    /// Dark pixels inside a rectangle given in PDF space (y up), the page
    /// drawn at 1× with its widgets, as a reader shows it.
    private func darkPixels(_ data: Data, in rect: CGRect) throws -> Int {
        let width = 612, height = 792
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            try PDFKitAnnotationLock.run {
                let page = try #require(PDFDocument(data: data)?.page(at: 0))
                page.draw(with: .mediaBox, to: context)
            }
        }
        var count = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) where pixels[((height - 1 - y) * width + x) * 4] < 100 { count += 1 }
        }
        return count
    }

    // MARK: - Reading the form

    @Test func radioGroupsAndChoicesAreReportedWithTheirOptions() throws {
        let fields = try PDFForm.fields(in: SyntheticDocuments.acroFormPDF(fields: [radio, dropdown, list]))
        let plan = fields.filter { $0.name == "plan" }
        #expect(plan.count == 3, "one entry per button, as for every widget")
        #expect(plan.allSatisfy { $0.kind == .radio(options: ["Basic", "Premium", "Québec"]) && $0.value == "Basic" && $0.isFillable })
        let region = try #require(fields.first { $0.name == "region" })
        #expect(region.kind == .choice(options: ["Ontario", "Québec", "São Paulo"]) && region.value == "Ontario" && region.isFillable)
        let color = try #require(fields.first { $0.name == "color" })
        #expect(color.kind == .choice(options: ["Red", "Green", "Blue"]) && color.isFillable)
        #expect(!region.isCheckbox && !plan[0].isCheckbox)
    }

    // MARK: - Filling

    @Test func aDropdownTakesOneOfItsOptionsAndDrawsIt() throws {
        let data = SyntheticDocuments.acroFormPDF(fields: [dropdown, list])
        let filled = try PDFForm.filled(data, with: ["region": .choice("Québec"), "color": .choice("Blue")])
        let region = try #require(field("region", in: filled))
        #expect(region.text == "Québec", "another reader's stored value")
        #expect(field("color", in: filled)?.text == "Blue")
        let drawn = region.look
        #expect(drawn.contains("bec) Tj") && !drawn.contains("Ontario"), "the dropdown still draws its old choice: \(drawn.prefix(200))")
        let again = try PDFForm.fields(in: filled)
        #expect(again.first { $0.name == "region" }.map { $0.value == "Québec" && $0.isFillable } == true, "still a field")
    }

    @Test func aRadioGroupTurnsOneButtonOnAndTheOthersOff() throws {
        let data = SyntheticDocuments.acroFormPDF(fields: [radio])
        // Before: Basic is on (the first button, left 72).
        #expect(try darkPixels(data, in: CGRect(x: 72, y: 610, width: 20, height: 20)) > 50)
        let filled = try PDFForm.filled(data, with: ["plan": .choice("Premium")])
        let plan = try #require(field("plan", in: filled))
        #expect(plan.name == "Premium")
        let states = plan.buttons
        #expect(states.map(\.state) == ["Off", "Premium", "Off"], "\(states)")
        #expect(states.count == 3 && states[1].looks.contains("Premium"), "its /AS names a look it has")
        #expect(states.allSatisfy { $0.looks.contains("Off") })
        #expect(try darkPixels(filled, in: CGRect(x: 172, y: 610, width: 20, height: 20)) > 50, "Premium is not drawn on")
        #expect(try darkPixels(filled, in: CGRect(x: 72, y: 610, width: 20, height: 20)) == 0, "Basic is still drawn on")
        #expect(try PDFForm.fields(in: filled).filter { $0.name == "plan" }.allSatisfy { $0.value == "Premium" && $0.isFillable })
    }

    @Test func anAccentedButtonNameRoundTrips() throws {
        let filled = try PDFForm.filled(SyntheticDocuments.acroFormPDF(fields: [radio]), with: ["plan": .choice("Québec")])
        let plan = try #require(field("plan", in: filled))
        #expect(plan.name == "Québec")
        #expect(plan.buttons.map(\.state) == ["Off", "Off", "Québec"])
        #expect(try darkPixels(filled, in: CGRect(x: 272, y: 610, width: 20, height: 20)) > 50)
    }

    /// Filling only a text field still saves the whole form through PDFKit,
    /// which would garble every accented button name; the names stay as the
    /// form spelled them.
    @Test func fillingTextLeavesAccentedButtonNamesAsTheyWere() throws {
        let data = SyntheticDocuments.acroFormPDF(fields: [radio, .init(name: "customer")])
        let filled = try PDFForm.filled(data, with: ["customer": .text("Ana")])
        let plan = try #require(field("plan", in: filled))
        #expect(plan.buttons.count == 3 && plan.buttons[2].looks.contains("Québec"), "\(plan.buttons)")
        #expect(plan.name == "Basic" && plan.buttons.map(\.state) == ["Basic", "Off", "Off"])
        #expect(try PDFForm.fields(in: filled).first { $0.name == "plan" }?.kind == .radio(options: ["Basic", "Premium", "Québec"]))

        // The accented button the one chosen: it stays chosen, by its name.
        var chosen = radio
        chosen.value = "Québec"
        let refilled = try PDFForm.filled(SyntheticDocuments.acroFormPDF(fields: [chosen, .init(name: "customer")]),
                                          with: ["customer": .text("Ana")])
        let kept = try #require(field("plan", in: refilled))
        #expect(kept.name == "Québec" && kept.buttons.map(\.state) == ["Off", "Off", "Québec"], "\(kept.name ?? "nil") \(kept.buttons)")
    }

    /// Fields under a parent field are known by their full names, as PDFKit
    /// names them, so the facts read for them are found.
    @Test func fieldsUnderAParentAreFilledByTheirFullNames() throws {
        let data = SyntheticDocuments.acroFormPDF(fields: [radio, dropdown], parentName: "page1")
        let fields = try PDFForm.fields(in: data)
        #expect(Set(fields.map(\.name)) == ["page1.plan", "page1.region"])
        #expect(fields.allSatisfy { $0.isFillable })
        let filled = try PDFForm.filled(data, with: ["page1.plan": .choice("Premium"), "page1.region": .choice("São Paulo")])
        #expect(field("page1.plan", in: filled)?.name == "Premium")
        #expect(field("page1.region", in: filled)?.text == "São Paulo")
    }

    /// A dropdown you may also type in, holding typed words: still offered,
    /// and choosing one of its options works.
    @Test func aDropdownHoldingTypedWordsCanStillBeChosen() throws {
        let editable = Spec(type: "Ch", name: "city", value: "Typed town", flags: 131_072 | 262_144, options: ["Lyon", "Nice"])
        let data = SyntheticDocuments.acroFormPDF(fields: [editable])
        let city = try #require(try PDFForm.fields(in: data).first)
        #expect(city.kind == .choice(options: ["Lyon", "Nice"]) && city.value == "Typed town" && city.isFillable)
        let filled = try PDFForm.filled(data, with: ["city": .choice("Nice")])
        #expect(field("city", in: filled)?.text == "Nice")
    }

    /// The author's limits survive a choice, as they do text.
    @Test func aRestrictedFormStaysRestrictedAfterAChoice() throws {
        let data = SyntheticDocuments.restrictedAcroFormPDF(fields: [dropdown])
        let filled = try PDFForm.filled(data, with: ["region": .choice("Québec")])
        let document = try #require(PDFDocument(data: filled))
        #expect(!document.allowsCopying)
        #expect(try PDFForm.fields(in: filled).first?.value == "Québec")
    }

    // MARK: - Refusals

    @Test func whatTheFormDoesNotOfferIsRefusedAndNothingIsWritten() throws {
        let data = SyntheticDocuments.acroFormPDF(fields: [radio, dropdown, .init(name: "customer"), .init(type: "Btn", name: "agreed")])
        #expect(throws: FormError.notAnOption("plan")) { try PDFForm.filled(data, with: ["plan": .choice("Gold")]) }
        #expect(throws: FormError.notAnOption("region")) { try PDFForm.filled(data, with: ["region": .choice("Mars")]) }
        #expect(throws: FormError.notAnOption("plan")) { try PDFForm.filled(data, with: ["plan": .choice("Off")]) }
        #expect(throws: FormError.wrongKind("plan")) { try PDFForm.filled(data, with: ["plan": .text("Premium")]) }
        #expect(throws: FormError.wrongKind("plan")) { try PDFForm.filled(data, with: ["plan": .checked(true)]) }
        #expect(throws: FormError.wrongKind("region")) { try PDFForm.filled(data, with: ["region": .text("Québec")]) }
        #expect(throws: FormError.wrongKind("customer")) { try PDFForm.filled(data, with: ["customer": .choice("Ontario")]) }
        #expect(throws: FormError.wrongKind("agreed")) { try PDFForm.filled(data, with: ["agreed": .choice("Yes")]) }
        // One refusal among good values: nothing is written.
        #expect(throws: FormError.notAnOption("region")) {
            try PDFForm.filled(data, with: ["plan": .choice("Premium"), "region": .choice("Mars")])
        }
    }

    /// Shapes this does not fill: kept as they were, said to be unfillable,
    /// and refused if asked.
    @Test(arguments: [
        ("several choices", Spec(type: "Ch", name: "odd", value: "Red", flags: 2_097_152, options: ["Red", "Green"])),
        ("export names", Spec(type: "Ch", name: "odd", value: "r", rawOptions: "[(r) (Red)] [(g) (Green)]")),
        ("radio /Opt", Spec(type: "Btn", name: "odd", value: "Basic", flags: 49_152, options: ["Basic", "Premium"], radioOpt: "[(A) (B)]")),
    ])
    func shapesThisDoesNotFillAreKeptAndRefused(_ label: String, _ spec: Spec) throws {
        let data = SyntheticDocuments.acroFormPDF(fields: [spec])
        let fields = try PDFForm.fields(in: data)
        #expect(!fields.isEmpty && fields.allSatisfy { !$0.isFillable && $0.kind == .other }, "\(label): \(fields)")
        #expect(throws: FormError.wrongKind("odd"), "\(label)") { try PDFForm.filled(data, with: ["odd": .choice("Green")]) }
    }

    @Test(arguments: [49_152 | 1, 131_072 | 1])
    func readOnlyChoicesAreRefused(_ flags: Int) throws {
        let spec = flags & 32_768 != 0
            ? Spec(type: "Btn", name: "locked", value: "Basic", flags: flags, options: ["Basic", "Premium"])
            : Spec(type: "Ch", name: "locked", value: "Ontario", flags: flags, options: ["Ontario", "Québec"])
        let data = SyntheticDocuments.acroFormPDF(fields: [spec])
        #expect(try PDFForm.fields(in: data).allSatisfy { !$0.isFillable })
        #expect(throws: FormError.readOnlyField("locked")) {
            try PDFForm.filled(data, with: ["locked": .choice(flags & 32_768 != 0 ? "Premium" : "Québec")])
        }
    }

    // MARK: - Through export

    /// A filled copy with a radio group and a dropdown, exported unchanged
    /// under a password: still a form, with the choices made, as the export
    /// sheet's note promises. The chosen button's name has an accent: the
    /// password copy is saved through PDFKit too, which would garble it.
    @Test func aFilledChoiceFormKeepsItsFieldsUnderAPassword() async throws {
        let fixture = try ExportFixture()
        let filled = try PDFForm.filled(SyntheticDocuments.acroFormPDF(fields: [radio, dropdown]),
                                        with: ["plan": .choice("Québec"), "region": .choice("Québec")])
        let item = try await fixture.importer.importItem(.data(filled, name: "Choices"))
        let pages = try await fixture.store.pages(of: item.id)
        let options = ExportOptions(format: .pdf, paperSize: .original)
        #expect(try await fixture.exporter.formFieldFate(of: pages, options: options, password: "correct-horse") == .kept)
        let output = try await fixture.exporter.export(itemName: item.name, pages: pages, options: options, password: "correct-horse")
        defer { output.removeTemporaryFiles() }
        let written = try Data(contentsOf: output.files[0])
        let document = try #require(PDFDocument(data: written))
        #expect(document.isLocked && document.unlock(withPassword: "correct-horse"))
        let plan = try #require(field("plan", in: written, password: "correct-horse"), "the radio group is no longer a field")
        #expect(plan.name == "Québec", "\(plan.name ?? "nil")")
        #expect(plan.buttons.map(\.state) == ["Off", "Off", "Québec"], "\(plan.buttons)")
        #expect(plan.buttons.count == 3 && plan.buttons[2].looks.contains("Québec"))
        #expect(field("region", in: written, password: "correct-horse")?.text == "Québec", "the dropdown is no longer a field")
    }
}
