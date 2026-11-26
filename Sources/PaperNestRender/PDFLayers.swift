import CoreGraphics
import Foundation

/// One layer of a PDF: an optional content group, which drawings, plans and
/// maps use to let a reader show or hide parts of a page.
public struct PDFLayer: Hashable, Sendable, Identifiable {
    /// Its place in the file's list of layers (`/OCGs`), which is how a
    /// choice of shown and hidden layers is kept.
    public let index: Int
    /// The name the file gives it; nil when it gives none.
    public let name: String?
    public let isVisibleByDefault: Bool
    /// Locked by the file's author (`/Locked`): shown as the file has it,
    /// and not to be switched.
    public let isLocked: Bool
    /// How deep it sits in the file's own arrangement of its layers
    /// (`/Order`), for indenting.
    public let depth: Int

    public var id: Int { index }
}

/// A PDF's layers, in the order the file arranges them.
public struct PDFLayerList: Equatable, Sendable {
    public let layers: [PDFLayer]
    /// Whether layers can be shown and hidden here: not for an encrypted
    /// file, nor one whose layers could not be found in its bytes.
    public let canChange: Bool

    /// The layers the file hides until someone shows them.
    public var hiddenByDefault: Set<Int> { Set(layers.filter { !$0.isVisibleByDefault }.map(\.index)) }
}

/// A PDF's layers: read with Core Graphics, and shown or hidden by writing
/// the file's default view of them again (`/OCProperties /D`) in an update
/// appended to a copy of the file, which Core Graphics then draws as it
/// says. The original is never changed.
public enum PDFLayers {
    /// The layers of the PDF in `data`, or nil when it has none.
    public static func list(in data: Data) -> PDFLayerList? {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              let catalog = document.catalog else { return nil }
        var properties: CGPDFDictionaryRef?
        var groups: CGPDFArrayRef?
        guard CGPDFDictionaryGetDictionary(catalog, "OCProperties", &properties), let properties,
              CGPDFDictionaryGetArray(properties, "OCGs", &groups), let groups else { return nil }
        var dictionaries: [(index: Int, dictionary: CGPDFDictionaryRef)] = []
        for index in 0..<CGPDFArrayGetCount(groups) {
            var group: CGPDFDictionaryRef?
            if CGPDFArrayGetDictionary(groups, index, &group), let group { dictionaries.append((index, group)) }
        }
        guard !dictionaries.isEmpty else { return nil }
        func index(of group: CGPDFDictionaryRef) -> Int? { dictionaries.first { $0.dictionary == group }?.index }
        func members(_ array: CGPDFArrayRef?) -> Set<Int> {
            guard let array else { return [] }
            var found = Set<Int>()
            for position in 0..<CGPDFArrayGetCount(array) {
                var group: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(array, position, &group), let group, let index = index(of: group) { found.insert(index) }
            }
            return found
        }

        var view: CGPDFDictionaryRef?
        _ = CGPDFDictionaryGetDictionary(properties, "D", &view)
        func array(_ key: String) -> CGPDFArrayRef? {
            guard let view else { return nil }
            var value: CGPDFArrayRef?
            return CGPDFDictionaryGetArray(view, key, &value) ? value : nil
        }
        var base: UnsafePointer<CChar>?
        let startsOff = view.map { CGPDFDictionaryGetName($0, "BaseState", &base) } == true
            && base.map { String(cString: $0) } == "OFF"
        let on = members(array("ON")), off = members(array("OFF")), locked = members(array("Locked"))

        // The file's own arrangement: a layer, then an array of the layers
        // under it; a label (a string) heads a group of its own.
        var placed: [(index: Int, depth: Int)] = []
        func walk(_ order: CGPDFArrayRef, depth: Int) {
            guard depth < 16 else { return }
            for position in 0..<CGPDFArrayGetCount(order) {
                var group: CGPDFDictionaryRef?
                var nested: CGPDFArrayRef?
                if CGPDFArrayGetDictionary(order, position, &group), let group, let index = index(of: group),
                   !placed.contains(where: { $0.index == index }) {
                    placed.append((index, depth))
                } else if CGPDFArrayGetArray(order, position, &nested), let nested {
                    walk(nested, depth: depth + 1)
                }
            }
        }
        if let order = array("Order") { walk(order, depth: 0) }
        for (index, _) in dictionaries where !placed.contains(where: { $0.index == index }) { placed.append((index, 0)) }
        // Depth counted from the shallowest layer shown, so a file that
        // nests everything under one label does not indent everything.
        let shallowest = placed.map(\.depth).min() ?? 0

        let layers = placed.map { entry -> PDFLayer in
            let group = dictionaries.first { $0.index == entry.index }!.dictionary
            var name: CGPDFStringRef?
            let text = CGPDFDictionaryGetString(group, "Name", &name) ? name.flatMap { CGPDFStringCopyTextString($0) as String? } : nil
            let visible = startsOff ? on.contains(entry.index) : !off.contains(entry.index)
            return PDFLayer(index: entry.index, name: text.flatMap { $0.isEmpty ? nil : $0 }, isVisibleByDefault: visible,
                            isLocked: locked.contains(entry.index), depth: entry.depth - shallowest)
        }
        let canChange = !document.isEncrypted && showing(data, hidden: off) != nil
        return PDFLayerList(layers: layers, canChange: canChange)
    }

    /// A copy of the PDF in `data` that shows every layer but those whose
    /// indexes are in `hidden`, for drawing on screen. Nil when the file is
    /// encrypted or its layers cannot be found in its bytes.
    ///
    /// The file's default view is rewritten in the smallest object that
    /// holds it (the view itself, the layer properties, or the catalog),
    /// without the automatic states (`/AS`) that would otherwise override
    /// the choice, in an update of the same kind as the file's last: a
    /// classic table, or a cross-reference stream, which Core Graphics needs.
    public static func showing(_ data: Data, hidden: Set<Int>) -> Data? {
        guard let file = PDFObjectFile(data), !file.isEncrypted, file.bytes.count < Int(UInt32.max),
              let root = file.trailer["Root"]?.reference, var catalog = file.object(root)?.dictionary,
              let propertiesValue = catalog["OCProperties"], var properties = file.resolved(propertiesValue)?.dictionary,
              let groups = file.resolved(properties["OCGs"])?.array,
              groups.allSatisfy({ $0.reference != nil }) else { return nil }
        let hiddenGroups = hidden.sorted().filter { $0 >= 0 && $0 < groups.count }.map { groups[$0] }

        func rewritten(_ view: PDFDictionary?) -> PDFDictionary {
            var view = view ?? PDFDictionary()
            for key in ["BaseState", "ON", "OFF", "AS"] { view[key] = nil }
            view["BaseState"] = .name("/ON")
            view["OFF"] = .array(hiddenGroups)
            return view
        }
        let object: (number: Int, text: String)
        if let viewNumber = properties["D"]?.reference {
            guard let view = file.object(viewNumber)?.dictionary else { return nil }
            object = (viewNumber, rewritten(view).text)
        } else {
            properties["D"] = .dictionary(rewritten(properties["D"]?.dictionary))
            if let propertiesNumber = propertiesValue.reference {
                object = (propertiesNumber, properties.text)
            } else {
                catalog["OCProperties"] = .dictionary(properties)
                object = (root, catalog.text)
            }
        }
        return Data(appending([object], to: file))
    }

    /// The file with `objects` written again in an update appended to it.
    static func appending(_ objects: [(number: Int, text: String)], to file: PDFObjectFile) -> [UInt8] {
        var out = file.bytes
        if out.last != 0x0A, out.last != 0x0D { out.append(0x0A) }
        var written: [(number: Int, generation: Int, offset: Int)] = []
        for object in objects.sorted(by: { $0.number < $1.number }) {
            let generation = file.generation(of: object.number)
            written.append((object.number, generation, out.count))
            out += Array("\(object.number) \(generation) obj\n\(object.text)\nendobj\n".utf8)
        }
        let highest = max(file.locations.keys.max() ?? 0, objects.map(\.number).max() ?? 0)
        let size = max(file.trailer["Size"].flatMap(PDFObjectFile.integer) ?? 0, highest + 1)
        var trailer = PDFDictionary()
        func carry(_ key: String) { if let value = file.trailer[key] { trailer[key] = value } }

        guard file.lastSectionIsStream else {
            let section = out.count
            var table = "xref\n"
            for entry in written { table += "\(entry.number) 1\n" + String(format: "%010d %05d n \n", entry.offset, entry.generation) }
            trailer["Size"] = .number(String(size))
            carry("Root"); carry("Info"); carry("ID")
            trailer["Prev"] = .number(String(file.lastSection))
            out += Array((table + "trailer\n\(trailer.text)\nstartxref\n\(section)\n%%EOF\n").utf8)
            return out
        }
        // A cross-reference stream, listing itself too.
        let streamNumber = size
        let section = out.count
        written.append((streamNumber, 0, section))
        var rows: [UInt8] = []
        for entry in written {
            rows.append(1)
            rows += withUnsafeBytes(of: UInt32(entry.offset).bigEndian, Array.init)
            rows += withUnsafeBytes(of: UInt16(entry.generation).bigEndian, Array.init)
        }
        trailer["Type"] = .name("/XRef")
        trailer["Size"] = .number(String(size + 1))
        trailer["W"] = .array([.number("1"), .number("4"), .number("2")])
        trailer["Index"] = .array(written.flatMap { [PDFValue.number(String($0.number)), .number("1")] })
        carry("Root"); carry("Info"); carry("ID")
        trailer["Prev"] = .number(String(file.lastSection))
        trailer["Length"] = .number(String(rows.count))
        out += Array("\(streamNumber) 0 obj\n\(trailer.text)\nstream\n".utf8) + rows
        out += Array("\nendstream\nendobj\nstartxref\n\(section)\n%%EOF\n".utf8)
        return out
    }
}
