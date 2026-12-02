import Foundation
import PDFKit
import PaperTackCore
import PaperTackRender

public enum FormError: Error, Equatable, Sendable {
    /// The PDF has no document-level `/AcroForm`. Most PDFs PaperTack itself
    /// writes are in this state: a widget annotation on a page is not a form.
    case noForm
    /// A value was offered for a field the form does not have. Refused rather
    /// than ignored, so a caller cannot believe it wrote something it did not.
    case noSuchField(String)
    /// Text was offered for a checkbox, a tick for a text field, or a value
    /// for an unsupported widget type. Refused
    /// rather than coerced: writing "true" into a name field, or ticking a box
    /// because a string was non-empty, is a guess about what was meant.
    case wrongKind(String)
    /// A read-only field cannot be changed, including through a writable
    /// widget with the same name as a read-only sibling.
    case readOnlyField(String)
    /// A choice that is not one of the options the field declares: a button
    /// the radio group does not have, or a dropdown entry it does not list.
    case notAnOption(String)
    case writeFailed
}

/// One field of a PDF's form.
/// What to put in a field. Typed rather than a bare string so a checkbox
/// cannot be "filled" with arbitrary text, and a mismatch is refused instead
/// of being quietly coerced into something the form never said.
public enum FormValue: Hashable, Sendable {
    case text(String)
    case checked(Bool)
    /// One of a radio group's buttons or a dropdown's entries, by the name
    /// the form gives it.
    case choice(String)
}

/// What kind of answer a field takes.
public enum FormFieldKind: Hashable, Sendable {
    case text
    /// A text field whose own formatting script writes a date in `format`
    /// (`PDFDateFormat`). Filled with `.text`, the date written that way.
    case date(format: String)
    case checkbox
    /// A dropdown, or a list choosing one: one of `options`, in the form's order.
    case choice(options: [String])
    /// Radio buttons: one of `options`, each the name the form gives a button.
    case radio(options: [String])
    /// Anything this cannot fill: a push button, a signature, a list choosing
    /// several, options with export names apart from their shown names, a
    /// radio group mapping its buttons through `/Opt`.
    case other
}

public struct FormField: Hashable, Sendable {
    public let name: String
    public let value: String
    /// Which page it sits on, counting from zero.
    public let pageIndex: Int
    /// Whether `filled(_:with:)` can set it: writable text fields,
    /// checkboxes, radio groups and dropdowns (or lists choosing one) can.
    ///
    /// Anything of kind `.other` cannot, and is reported with `false` rather
    /// than left out, so a caller can say what it cannot do instead of
    /// implying the form is done. Repeated names are also unsupported, except
    /// a radio group's buttons: PDFKit can write only one mirror's value or
    /// appearance even when every widget is explicitly updated, while it
    /// writes each radio button's own state.
    public let isFillable: Bool
    public let kind: FormFieldKind
    /// True for a checkbox, which takes `.checked` rather than `.text`.
    public var isCheckbox: Bool { kind == .checkbox }
}

/// Reading and filling the form a PDF already carries.
///
/// This does not *create* forms, and PDFKit cannot: it keeps an `/AcroForm` it
/// is given but never makes one. Checks about what a filled file contains go
/// through Core Graphics, because PDFKit reports a `fieldName` for a widget
/// whether or not the document has a form at all.
public enum PDFForm {
    /// PDFKit's work here happens one caller at a time.
    ///
    /// Reading a page's annotations makes PDFKit build each widget, and
    /// building one makes it resolve the font named in the field's `/DA`
    /// appearance string — `/Helv` in most forms Acrobat writes, which is not
    /// a real PostScript name, so CoreText goes looking for it over
    /// **synchronous XPC**. Blocking like that on several of Swift
    /// concurrency's cooperative threads at once deadlocks: measured, eight
    /// concurrent `filled` calls in a task group never returned, not one of
    /// them, while the same eight on plain threads finished in 0.07s. Why the
    /// pool cannot recover is inside CoreText and is not claimed here.
    ///
    /// It is the app's one PDFKit annotation lock, shared with page drawing and the
    /// link reader: a lock of this file's own would still let them into
    /// PDFKit at the same time as a fill.
    private static let pdfKit = PDFKitAnnotationLock.shared

    /// Every field of the document's form, in page order: one entry per
    /// widget, so a radio group appears once per button, each entry carrying
    /// the whole group's options and its one value.
    ///
    /// Empty when there is no form — which is not an error, just an answer.
    public static func fields(in data: Data) throws -> [FormField] {
        pdfKit.lock()
        defer { pdfKit.unlock() }
        guard let facts = try fieldFacts(in: data) else { return [] }
        guard let document = PDFDocument(data: data) else { throw FormError.writeFailed }
        var found: [(annotation: PDFAnnotation, name: String, page: Int)] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations {
                if let name = annotation.fieldName { found.append((annotation, name, index)) }
            }
        }
        let groups = Dictionary(grouping: found.map(\.annotation), by: { $0.fieldName ?? "" })
        let counts = groups.mapValues(\.count)
        return found.map { widget in
            let annotation = widget.annotation, name = widget.name
            let group = groups[name] ?? [annotation]
            let readOnly = facts[name]?.isReadOnly == true || group.contains(where: \.isReadOnly)
            let kind: FormFieldKind
            let value: String
            if isCheckbox(annotation) {
                kind = .checkbox
                value = annotation.buttonWidgetState == .onState ? "on" : "off"
            } else if annotation.widgetFieldType == .text {
                // A date field only when the form's own script says which
                // pattern, and it is one this reads; any doubt, plain text.
                kind = facts[name]?.formatScript.flatMap(PDFDateFormat.init(script:)).map { .date(format: $0.pattern) } ?? .text
                value = annotation.widgetStringValue ?? ""
            } else if let options = radioOptions(name, group, facts) {
                kind = .radio(options: options)
                value = group.first { $0.buttonWidgetState == .onState }.map { buttonName($0) } ?? ""
            } else if let options = choiceOptions(name, group, facts) {
                kind = .choice(options: options)
                value = annotation.widgetStringValue ?? ""
            } else {
                kind = .other
                value = annotation.widgetStringValue ?? ""
            }
            // Repeated names stay unfillable, except a radio group's buttons:
            // PDFKit writes each button's own state, checked by tests.
            var single = counts[name] == 1
            if case .radio = kind { single = true }
            return FormField(name: name, value: value, pageIndex: widget.page,
                             isFillable: kind != .other && !readOnly && single, kind: kind)
        }
    }

    /// The document with `values` written into its fields.
    ///
    /// Filling **does not flatten**: each field stays a field and the next
    /// reader can change it. That is what filling a form means, and the result
    /// must not be described as locked or final.
    public static func filled(_ data: Data, with values: [String: FormValue]) throws -> Data {
        pdfKit.lock()
        defer { pdfKit.unlock() }
        guard let facts = try fieldFacts(in: data) else { throw FormError.noForm }
        guard let document = PDFDocument(data: data) else { throw FormError.writeFailed }

        var widgets: [String: [PDFAnnotation]] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations {
                if let name = annotation.fieldName {
                    widgets[name, default: []].append(annotation)
                }
            }
        }
        // Every name is checked before anything is written, so a refusal
        // leaves the document untouched rather than half filled.
        for name in values.keys where widgets[name] == nil {
            throw FormError.noSuchField(name)
        }
        // Every widget sharing a name is checked before any mutation, including
        // inherited read-only flags. Updating only the first leaves stale values
        // or appearances elsewhere in the same form.
        for (name, value) in values {
            let group = widgets[name] ?? []
            guard facts[name]?.isReadOnly != true, !group.contains(where: \.isReadOnly) else {
                throw FormError.readOnlyField(name)
            }
            switch value {
            case .text:
                guard group.count == 1, group[0].widgetFieldType == .text else { throw FormError.wrongKind(name) }
            case .checked:
                guard group.count == 1, isCheckbox(group[0]) else { throw FormError.wrongKind(name) }
            case .choice(let option):
                guard let options = radioOptions(name, group, facts) ?? choiceOptions(name, group, facts) else {
                    throw FormError.wrongKind(name)
                }
                guard options.contains(option) else { throw FormError.notAnOption(name) }
            }
        }
        restoreButtonNames(in: document)
        for (name, value) in values {
            let group = widgets[name] ?? []
            switch value {
            case .text(let text):
                group.forEach { $0.widgetStringValue = text }
            case .checked(let on):
                // PDFKit writes both `/V` and `/AS` from this, using the
                // widget's own on-state name rather than an assumed one.
                group.forEach { $0.buttonWidgetState = on ? .onState : .offState }
            case .choice(let option):
                if radioOptions(name, group, facts) != nil {
                    // Each button by its own on-state name: every other one off
                    // first, then the chosen one on. PDFKit writes the group's
                    // `/V` and each button's `/AS` from these, its look
                    // included; turning a button off after the chosen one is on
                    // empties the whole group (measured: every `/AS` `/Off`, no
                    // `/V`).
                    let chosen = group.filter { buttonName($0) == option }
                    for button in group where buttonName(button) != option { button.buttonWidgetState = .offState }
                    for button in chosen { button.buttonWidgetState = .onState }
                } else {
                    group.forEach { $0.widgetStringValue = option }
                }
            }
        }
        guard let written = document.dataRepresentation() else { throw FormError.writeFailed }
        // A filled copy of a form whose author switched copying or printing
        // off has to be as closed as the form. PDFKit keeps a document's
        // encryption when it writes one it opened (measured on a USCIS form:
        // still encrypted, copying still off), and this is here so that the
        // day it stops, filling a form fails instead of quietly producing an
        // open copy of a closed file.
        if let before = PageRenderer.permissions(ofPDF: data), before.isRestricted {
            guard let after = PageRenderer.permissions(ofPDF: written),
                  before.allowsCopying || !after.allowsCopying,
                  before.allowsPrinting || !after.allowsPrinting else { throw FormError.writeFailed }
        }
        return written
    }

    /// Before PDFKit saves a document that can carry buttons. PDFKit reads a
    /// button's on-state name as Latin-1 and writes it as UTF-8, so a save
    /// garbles an accented name, chosen or not (measured: `/Qu#C3#A9bec`
    /// written as `/Qu#c3#83#c2#a9bec`, the key of its look with it; Spanish
    /// "Sí" is the common case). Given the name as the form spells it, PDFKit
    /// writes the form's own bytes back, `/AS`, `/V` and look alike. A
    /// button already on is set on again under its name: PDFKit writes `/AS`
    /// and `/V` from the state it read, not from the renamed one (measured).
    ///
    /// Call with the PDFKit annotation lock held: it reads every widget.
    static func restoreButtonNames(in document: PDFDocument) {
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for button in page.annotations where button.widgetFieldType == .button {
                let name = buttonName(button)
                guard name != button.buttonWidgetStateString else { continue }
                let wasOn = button.buttonWidgetState == .onState
                button.buttonWidgetStateString = name
                if wasOn { button.buttonWidgetState = .onState }
            }
        }
    }

    private static func isCheckbox(_ widget: PDFAnnotation) -> Bool {
        widget.widgetFieldType == .button && widget.widgetControlType == .checkBoxControl
    }

    /// The buttons of a radio group this can fill, by their on-state names in
    /// the form's order; nil for anything else. Every widget of the name must
    /// be a radio button, the form's own dictionaries must say so (no facts
    /// read for the name means no), and the group must not map its buttons
    /// through `/Opt`, whose export names this does not read.
    private static func radioOptions(_ name: String, _ group: [PDFAnnotation], _ facts: [String: FieldFacts]) -> [String]? {
        guard let fact = facts[name], fact.type == "Btn", fact.flags & radioFlag != 0, fact.flags & pushButtonFlag == 0,
              !fact.hasOptions, !group.isEmpty,
              group.allSatisfy({ $0.widgetFieldType == .button && $0.widgetControlType == .radioButtonControl })
        else { return nil }
        var options: [String] = []
        for button in group where !options.contains(buttonName(button)) {
            options.append(buttonName(button))
        }
        guard options.allSatisfy({ !$0.isEmpty && $0 != "Off" }) else { return nil }
        return options
    }

    /// The entries of a dropdown, or of a list choosing one, as the form's
    /// `/Opt` lists them; nil for anything else. Not a list choosing several,
    /// nor options whose exported names differ from those shown (PDFKit
    /// reads such a choice back wrong), nor a field whose facts were not read.
    private static func choiceOptions(_ name: String, _ group: [PDFAnnotation], _ facts: [String: FieldFacts]) -> [String]? {
        guard let fact = facts[name], fact.type == "Ch", fact.flags & multiSelectFlag == 0, !fact.hasExportNames,
              !fact.options.isEmpty, group.count == 1, group[0].widgetFieldType == .choice else { return nil }
        return fact.options
    }

    /// A button's on-state name as the form means it. PDFKit reads a name's
    /// bytes as Latin-1, so a name written as UTF-8 (`/Qu#C3#A9bec`, as PDF
    /// asks) comes back as "QuÃ©bec". Read as UTF-8 when its bytes are
    /// UTF-8; otherwise as PDFKit gives it.
    private static func buttonName(_ button: PDFAnnotation) -> String {
        let raw = button.buttonWidgetStateString
        guard raw.unicodeScalars.contains(where: { $0.value > 0x7F }),
              raw.unicodeScalars.allSatisfy({ $0.value <= 0xFF }),
              let decoded = String(bytes: raw.unicodeScalars.map { UInt8($0.value) }, encoding: .utf8) else { return raw }
        return decoded
    }

    private static let radioFlag = 1 << 15
    private static let pushButtonFlag = 1 << 16
    private static let multiSelectFlag = 1 << 21

    /// What the form's own dictionaries say about a field, by its full name.
    private struct FieldFacts {
        var flags = 0
        /// `/FT`, inherited.
        var type: String?
        /// A choice's plain `/Opt` entries, in order.
        var options: [String] = []
        /// Some `/Opt` entry is an export name with a shown name (or not text).
        var hasExportNames = false
        /// The field has an `/Opt` at all.
        var hasOptions = false
        /// Its formatting script (`/AA /F`), when it is JavaScript.
        var formatScript: String?
        /// Any of its actions is JavaScript (formatting, checking, a total).
        var hasJavaScript = false
        var isReadOnly: Bool { flags & 1 != 0 }
    }

    /// Whether the form carries scripts of its own: a field's formatting,
    /// checking or total, the form's calculation order, scripts for the
    /// whole document, or one run on opening. **PDFKit's save drops every
    /// one** (measured: `filled` and the export's PDFKit rewrite leave no
    /// JavaScript), so a filled copy, or an untouched form exported with a
    /// password or limits, keeps the answers and the fields but not these.
    /// False for a file this cannot read: nothing is claimed about it.
    public static func carriesScripts(in data: Data) -> Bool {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              let catalog = document.catalog else { return false }
        return withExtendedLifetime(document) {
            if let facts = try? fieldFacts(in: data), facts.values.contains(where: \.hasJavaScript) { return true }
            var form: CGPDFDictionaryRef?, order: CGPDFArrayRef?
            if CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
               CGPDFDictionaryGetArray(form, "CO", &order), let order, CGPDFArrayGetCount(order) > 0 { return true }
            var names: CGPDFDictionaryRef?, scripts: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
               CGPDFDictionaryGetDictionary(names, "JavaScript", &scripts), scripts != nil { return true }
            var opening: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(catalog, "OpenAction", &opening), let opening, isJavaScript(opening) { return true }
            return false
        }
    }

    private static func isJavaScript(_ action: CGPDFDictionaryRef) -> Bool {
        var type: UnsafePointer<Int8>?
        return CGPDFDictionaryGetName(action, "S", &type) && type.map { String(cString: $0) } == "JavaScript"
    }

    /// An action's script text, kept as a string or a stream.
    private static func scriptText(of action: CGPDFDictionaryRef) -> String? {
        var text: CGPDFStringRef?, stream: CGPDFStreamRef?
        if CGPDFDictionaryGetString(action, "JS", &text), let text { return CGPDFStringCopyTextString(text) as String? }
        if CGPDFDictionaryGetStream(action, "JS", &stream), let stream {
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(stream, &format) as Data? else { return nil }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        }
        return nil
    }

    /// Read from the original dictionaries: PDFKit can report a checkbox's
    /// `/Ff 1` as zero, and it does not say which options a dropdown's
    /// author gave or whether a list may choose several. Follows the form
    /// hierarchy to inherit flags, type and names before PDFKit is asked to
    /// construct widgets. Cycles and deep malformed trees are refused. Nil
    /// means there is no real document-level form.
    private static func fieldFacts(in data: Data) throws -> [String: FieldFacts]? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let catalog = document.catalog else { throw FormError.writeFailed }
        var form: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form else { return nil }
        var fields: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(form, "Fields", &fields), let fields,
              CGPDFArrayGetCount(fields) > 0 else { return nil }
        var facts: [String: FieldFacts] = [:]
        var visitedCount = 0
        func visit(_ field: CGPDFDictionaryRef, prefix: String, inheritedFlags: CGPDFInteger, inheritedType: String?,
                   depth: Int) throws {
            guard depth < 64, visitedCount < 4_096 else { throw FormError.writeFailed }
            visitedCount += 1
            var flags = inheritedFlags
            if !CGPDFDictionaryGetInteger(field, "Ff", &flags) { flags = inheritedFlags }
            var typeName: UnsafePointer<Int8>?
            let type = CGPDFDictionaryGetName(field, "FT", &typeName) ? typeName.map { String(cString: $0) } : inheritedType
            var title: CGPDFStringRef?
            let part = CGPDFDictionaryGetString(field, "T", &title)
                ? title.flatMap { CGPDFStringCopyTextString($0) } as String? : nil
            let name = part.map { prefix.isEmpty ? $0 : "\(prefix).\($0)" } ?? prefix
            var fact = facts[name] ?? FieldFacts()
            fact.flags |= Int(flags)
            fact.type = fact.type ?? type
            var actions: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(field, "AA", &actions), let actions {
                var found: [(String, CGPDFDictionaryRef)] = []
                CGPDFDictionaryApplyBlock(actions, { key, value, _ in
                    var action: CGPDFDictionaryRef?
                    if CGPDFObjectGetValue(value, .dictionary, &action), let action { found.append((String(cString: key), action)) }
                    return true
                }, nil)
                for (trigger, action) in found where isJavaScript(action) {
                    fact.hasJavaScript = true
                    if trigger == "F" { fact.formatScript = scriptText(of: action) }
                }
            }
            var options: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(field, "Opt", &options), let options {
                fact.hasOptions = true
                fact.options = []
                for index in 0..<CGPDFArrayGetCount(options) {
                    var entry: CGPDFStringRef?
                    if CGPDFArrayGetString(options, index, &entry), let entry,
                       let text = CGPDFStringCopyTextString(entry) as String? {
                        fact.options.append(text)
                    } else {
                        fact.hasExportNames = true
                    }
                }
            }
            facts[name] = fact
            var children: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(field, "Kids", &children), let children {
                for index in 0..<CGPDFArrayGetCount(children) {
                    var child: CGPDFDictionaryRef?
                    guard CGPDFArrayGetDictionary(children, index, &child), let child else { throw FormError.writeFailed }
                    try visit(child, prefix: name, inheritedFlags: flags, inheritedType: type, depth: depth + 1)
                }
            }
        }
        for index in 0..<CGPDFArrayGetCount(fields) {
            var field: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(fields, index, &field), let field else { throw FormError.writeFailed }
            try visit(field, prefix: "", inheritedFlags: 0, inheritedType: nil, depth: 0)
        }
        return facts
    }
}
