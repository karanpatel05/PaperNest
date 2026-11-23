import CoreGraphics
import XCTest
import PaperNestCore
import PaperNestStore

/// Fill Form with radio buttons and dropdowns, end to end: the options are
/// rows with a tick (no pop-up menu), a long dropdown folds and says its
/// choice, and the saved copy stores the choices, read back from the library
/// as another reader would. Each test makes its own library holding a form
/// written here byte by byte (the UI test target has no form writer).
/// Screenshots: `/tmp/pn-formchoice-shots`.
@MainActor final class FormChoiceUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private struct Seeded {
        let directory: URL
        let store: LibraryStore
        let item: ItemID
    }

    /// A PDF text string: a literal when ASCII, else UTF-16BE with its mark.
    private static func text(_ value: String) -> String {
        value.allSatisfy(\.isASCII) ? "(\(value))" : "<FEFF" + value.utf16.map { String(format: "%04X", $0) }.joined() + ">"
    }

    /// One page, a radio group `plan` (Basic, Premium), a dropdown `region`
    /// with accents, a seven-entry dropdown `size`, a text field `customer`.
    private static func formPDF() -> Data {
        let sizes = ["XXS", "XS", "S", "M", "L", "XL", "XXL"]
        let square = "0 0 0 rg 4 4 12 12 re f"
        let content = "BT /Helv 14 Tf 72 700 Td (Order form) Tj ET\n"
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [6 0 R 9 0 R 10 0 R 11 0 R] /DA (/Helv 0 Tf 0 g) >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 0 R >> >> "
                + "/Annots [7 0 R 8 0 R 9 0 R 10 0 R 11 0 R] /Contents 4 0 R >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)endstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            "<< /FT /Btn /T (plan) /V /Basic /Ff 49152 /Kids [7 0 R 8 0 R] >>",
        ]
        for (index, name) in ["Basic", "Premium"].enumerated() {
            let left = 72 + index * 100
            objects.append("<< /Type /Annot /Subtype /Widget /Parent 6 0 R /AS \(index == 0 ? "/Basic" : "/Off") "
                + "/AP << /N << /\(name) 12 0 R /Off 13 0 R >> >> /MK << /CA (l) >> /Rect [\(left) 610 \(left + 20) 630] /P 3 0 R /F 4 >>")
        }
        objects.append("<< /Type /Annot /Subtype /Widget /FT /Ch /T (region) /V (Ontario) /Ff 131072 /DA (/Helv 12 Tf 0 g) "
            + "/Opt [\(["Ontario", "Québec", "São Paulo"].map(text).joined(separator: " "))] /Rect [72 560 300 590] /P 3 0 R /F 4 >>")
        objects.append("<< /Type /Annot /Subtype /Widget /FT /Ch /T (size) /V (M) /Ff 131072 /DA (/Helv 12 Tf 0 g) "
            + "/Opt [\(sizes.map(text).joined(separator: " "))] /Rect [72 510 300 540] /P 3 0 R /F 4 >>")
        objects.append("<< /Type /Annot /Subtype /Widget /FT /Tx /T (customer) /V () /DA (/Helv 12 Tf 0 g) /Rect [72 460 300 490] /P 3 0 R /F 4 >>")
        objects.append("<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length \(square.utf8.count) >>\nstream\n\(square)\nendstream")
        objects.append("<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length 0 >>\nstream\n\nendstream")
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

    private func seed() async throws -> Seeded {
        let directory = URL(fileURLWithPath: "/tmp/papernest-formchoice-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let staged = try store.assets.store(Self.formPDF(), kind: .pdf, originalFilename: "Order.pdf")
        // The page is the PDF's own 612 × 792, so the document counts as
        // untouched and Fill Form reads its fields.
        let item = try await store.createItem(kind: .document, name: "Order", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(staged.id, index: 0)),
        ], assets: [staged])
        return Seeded(directory: directory, store: store, item: item.id)
    }

    private func launch(_ directory: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperNestLibraryPath", directory.path, "-PaperNestDebugSkipWelcome", "YES",
                               "-PaperNestDebugOpenItem", "Order", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-formchoice-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// The document open, or opened from Home if the launch option missed it.
    private func waitForDocument(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let page = app.images["document-page-image"]
        if page.waitForExistence(timeout: 20) { return }
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Order")).firstMatch
        if row.exists { row.tap() }
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the document did not open", file: file, line: line)
    }

    /// Brings a row of the form into reach by scrolling the form itself. A
    /// form builds only the rows on screen, so a row further down does not
    /// exist until it is scrolled to.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 15), "no form", file: file, line: line)
        for _ in 0..<10 where !(element.exists && element.isHittable) { form.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) is not in reach in the form", file: file, line: line)
    }

    /// The value another reader stores for each of the copy's fields: a
    /// name for a radio group, text for the rest.
    private func storedValues(_ store: LibraryStore, besides original: ItemID) async throws -> [String: String] {
        var copies: [PaperNestCore.LibraryItem] = []
        for _ in 0..<150 {
            copies = try await store.items(in: .all).map(\.item).filter { $0.id != original }
            if !copies.isEmpty { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        let copy = try XCTUnwrap(copies.first, "no copy was saved")
        let pages = try await store.pages(of: copy.id)
        let page = try XCTUnwrap(pages.first)
        let asset = try XCTUnwrap(page.content.assetID)
        let data = try await store.assetData(asset).0
        let document = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        return withExtendedLifetime(document) {
            var values: [String: String] = [:]
            var form: CGPDFDictionaryRef?, fields: CGPDFArrayRef?
            guard let catalog = document.catalog, CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
                  CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return values }
            for index in 0..<CGPDFArrayGetCount(fields) {
                var field: CGPDFDictionaryRef?, title: CGPDFStringRef?, text: CGPDFStringRef?
                var name: UnsafePointer<Int8>?
                guard CGPDFArrayGetDictionary(fields, index, &field), let field,
                      CGPDFDictionaryGetString(field, "T", &title), let title,
                      let key = CGPDFStringCopyTextString(title) as String? else { continue }
                if CGPDFDictionaryGetName(field, "V", &name), let name {
                    values[key] = String(cString: name)
                } else if CGPDFDictionaryGetString(field, "V", &text), let text {
                    values[key] = CGPDFStringCopyTextString(text) as String?
                }
            }
            return values
        }
    }

    func testChooseARadioButtonAndDropdownEntriesAndSaveACopy() async throws {
        let seeded = try await seed()
        let app = launch(seeded.directory)
        defer { app.terminate() }
        waitForDocument(app)
        let fill = app.buttons["editor-fill-form"]
        app.revealInDocumentTools(fill)
        fill.tap()

        // The radio group: a row per button, Basic ticked as the form has it.
        let basic = app.buttons["form-option-plan-0"], premium = app.buttons["form-option-plan-1"]
        reveal(premium, in: app)
        XCTAssertEqual(basic.label, "Basic")
        XCTAssertEqual(basic.value as? String, "Selected")
        XCTAssertNotEqual(premium.value as? String, "Selected")
        snap(app, "form")
        premium.tap()
        XCTAssertEqual(premium.value as? String, "Selected")
        XCTAssertNotEqual(basic.value as? String, "Selected", "two buttons of one group ticked")

        // The dropdown with accents, as rows.
        let quebec = app.buttons["form-option-region-1"]
        reveal(quebec, in: app)
        XCTAssertEqual(quebec.label, "Québec")
        quebec.tap()
        XCTAssertEqual(quebec.value as? String, "Selected")

        // Seven entries fold under a row that says the current choice; it
        // opens to choose and folds again with the new choice said.
        let sizes = app.buttons["form-choices-size"]
        reveal(sizes, in: app)
        XCTAssertEqual(sizes.value as? String, "M", "the folded row does not say the current choice")
        XCTAssertFalse(app.buttons["form-option-size-5"].exists, "seven entries shown unfolded")
        sizes.tap()
        let xl = app.buttons["form-option-size-5"]
        reveal(xl, in: app)
        XCTAssertEqual(xl.label, "XL")
        XCTAssertEqual(app.buttons["form-option-size-3"].value as? String, "Selected", "M is not ticked")
        snap(app, "open-list")
        xl.tap()
        XCTAssertTrue(xl.waitForNonExistence(timeout: 5), "the list stayed open after a choice")
        XCTAssertEqual(sizes.value as? String, "XL")
        snap(app, "chosen")

        let save = app.buttons["form-save-copy"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        // The "Saved" row is at the top of a form now scrolled down: the
        // button turning off and the library are what say it.
        XCTAssertTrue(NSPredicate(format: "isEnabled == false").evaluate(with: save) || {
            let off = expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: save)
            return XCTWaiter().wait(for: [off], timeout: 30) == .completed
        }(), "Save Copy is still on: the copy was not saved")

        let stored = try await storedValues(seeded.store, besides: seeded.item)
        XCTAssertEqual(stored["plan"], "Premium")
        XCTAssertEqual(stored["region"], "Québec")
        XCTAssertEqual(stored["size"], "XL")
        XCTAssertEqual(stored["customer"] ?? "", "", "an untouched field was written")
    }
}
