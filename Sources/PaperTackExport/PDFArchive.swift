import CoreGraphics
import Foundation

/// An archival PDF: PDF/A-2b, the ISO format for keeping a document
/// readable for the long term, as it looks.
///
/// The exporter writes it (`ExportOptions.archival`): every page as a
/// picture with its words in an invisible layer, so no font of the original
/// goes unembedded and no colour is outside the sRGB output intent; no
/// encryption, comments, links or scripts. Core Graphics writes the output
/// intent and a metadata stream, but compresses the stream and fills in its
/// own producer and dates, so `finish` replaces the metadata, uncompressed,
/// with XMP that says exactly what the file's own information says. It also
/// marks pictures and masks for smoothing (`/Interpolate true`, which PDF/A
/// forbids) whatever it is told — a clipping mask even at an interpolation
/// quality of `.none` — so `finish` turns that flag off where it was written.
///
/// `problems` checks a written file against the rules of PDF/A-2b it can
/// check here; the exporter refuses to hand out a file it finds anything
/// wrong with. It is not a full validator: it is what can be verified on
/// the device.
enum PDFArchive {
    /// The sRGB output intent, for the PDF context's information.
    static var outputIntent: [CFString: Any] {
        var intent: [CFString: Any] = [
            kCGPDFXOutputIntentSubtype: "GTS_PDFA1",
            kCGPDFXOutputConditionIdentifier: "sRGB IEC61966-2.1",
            kCGPDFXRegistryName: "http://www.color.org",
            kCGPDFXInfo: "sRGB IEC61966-2.1",
        ]
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB) { intent[kCGPDFXDestinationOutputProfile] = srgb }
        return intent
    }

    /// A stand-in the context writes, so the catalog points at a metadata
    /// stream that `finish` then replaces.
    static let placeholderMetadata = Data(xmp(title: "", creator: "", producer: "", created: "", modified: "").utf8)

    // MARK: Finishing

    /// Turns off the smoothing flag, then replaces the file's metadata with
    /// uncompressed XMP agreeing with its information dictionary, in an
    /// update appended to the file.
    static func finish(_ url: URL) throws {
        var bytes = [UInt8](try Data(contentsOf: url))
        try unflagSmoothing(&bytes)
        guard let document = CGDataProvider(data: Data(bytes) as CFData).flatMap(CGPDFDocument.init),
              let info = document.info else { throw ExportError.archivalCheckFailed }
        let created = text(info, "CreationDate").flatMap(isoDate)
        let modified = text(info, "ModDate").flatMap(isoDate)
        guard let created, let modified else { throw ExportError.archivalCheckFailed }
        let metadata = Data(xmp(title: text(info, "Title") ?? "", creator: text(info, "Creator") ?? "",
                                producer: text(info, "Producer") ?? "", created: created, modified: modified,
                                author: text(info, "Author"), subject: text(info, "Subject"),
                                keywords: text(info, "Keywords")).utf8)

        let whole = String(decoding: bytes, as: UTF8.self)
        guard let object = firstMatch(#"/Metadata\s+(\d+)\s+0\s+R"#, in: whole).flatMap({ Int($0) }),
              let previous = lastMatch(#"startxref\s+(\d+)"#, in: whole).flatMap({ Int($0) }),
              let trailerStart = whole.range(of: "trailer", options: .backwards),
              let trailerEnd = whole.range(of: "startxref", options: .backwards, range: trailerStart.upperBound..<whole.endIndex)
        else { throw ExportError.archivalCheckFailed }
        let trailer = String(whole[trailerStart.upperBound..<trailerEnd.lowerBound])
        guard let size = firstMatch(#"/Size\s+(\d+)"#, in: trailer),
              let root = firstMatch(#"/Root\s+(\d+\s+\d+\s+R)"#, in: trailer),
              let identifier = firstMatch(#"/ID\s*(\[[^\]]*\])"#, in: trailer) else { throw ExportError.archivalCheckFailed }
        let infoEntry = firstMatch(#"/Info\s+(\d+\s+\d+\s+R)"#, in: trailer).map { " /Info \($0)" } ?? ""

        if bytes.last != UInt8(ascii: "\n") { bytes.append(UInt8(ascii: "\n")) }
        let offset = bytes.count
        bytes += Array("\(object) 0 obj\n<< /Type /Metadata /Subtype /XML /Length \(metadata.count) >>\nstream\n".utf8)
        bytes += [UInt8](metadata)
        bytes += Array("\nendstream\nendobj\n".utf8)
        let xref = bytes.count
        bytes += Array(("xref\n\(object) 1\n" + String(format: "%010d 00000 n \n", offset)
                        + "trailer\n<< /Size \(size) /Root \(root)\(infoEntry) /ID \(identifier) /Prev \(previous) >>\n"
                        + "startxref\n\(xref)\n%%EOF\n").utf8)
        try Data(bytes).write(to: url, options: .atomic)
    }

    /// Rewrites every `/Interpolate true` in an object's dictionary as
    /// `/Interpolate false`, in place: the same number of bytes, taking the
    /// space after `true`, so every offset in the file still holds. Only
    /// dictionaries are touched, found through the file's cross-reference
    /// table, never the data of a stream. Throws when the table cannot be
    /// read or a flag has no space after it to take.
    static func unflagSmoothing(_ bytes: inout [UInt8]) throws {
        let flag = Array("/Interpolate true".utf8), off = Array("/Interpolate false".utf8)
        guard bytes.firstRange(of: flag) != nil else { return }
        for start in try objectOffsets(in: bytes) {
            guard let span = dictionarySpan(in: bytes, object: start) else { continue }
            var at = span.lowerBound
            while let found = bytes[at..<span.upperBound].firstRange(of: flag) {
                let after = found.upperBound
                guard after + 1 < span.upperBound, isWhitespace(bytes[after]),
                      isWhitespace(bytes[after + 1]) || "/>[(<".utf8.contains(bytes[after + 1])
                else { throw ExportError.archivalCheckFailed }
                bytes.replaceSubrange(found.lowerBound...after, with: off)
                at = after + 1
            }
        }
    }

    /// Where each object in use starts, from the classic cross-reference
    /// table Core Graphics writes (one table, no streams of objects).
    private static func objectOffsets(in bytes: [UInt8]) throws -> [Int] {
        let tail = String(decoding: bytes.suffix(64), as: UTF8.self)
        guard let xref = lastMatch(#"startxref\s+(\d+)"#, in: tail).flatMap({ Int($0) }), xref < bytes.count,
              bytes[xref...].starts(with: Array("xref".utf8)) else { throw ExportError.archivalCheckFailed }
        let table = String(decoding: bytes[xref..<(bytes[xref...].firstRange(of: Array("trailer".utf8))?.lowerBound ?? bytes.count)],
                           as: UTF8.self)
        var offsets: [Int] = []
        for line in table.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ")
            if fields.count == 3, fields[2] == "n", let offset = Int(fields[0]), offset < bytes.count { offsets.append(offset) }
        }
        guard !offsets.isEmpty else { throw ExportError.archivalCheckFailed }
        return offsets
    }

    /// The bytes of the dictionary an object begins with, `<<` to `>>`,
    /// nested dictionaries and strings stepped over; nil when the object is
    /// not a dictionary.
    private static func dictionarySpan(in bytes: [UInt8], object start: Int) -> Range<Int>? {
        let lt = UInt8(ascii: "<"), gt = UInt8(ascii: ">")
        guard let obj = bytes[start..<min(bytes.count, start + 40)].firstRange(of: Array("obj".utf8)) else { return nil }
        var i = obj.upperBound
        while i < bytes.count, isWhitespace(bytes[i]) { i += 1 }
        guard i + 1 < bytes.count, bytes[i] == lt, bytes[i + 1] == lt else { return nil }
        let open = i
        var depth = 0
        while i + 1 < bytes.count {
            switch bytes[i] {
            case lt where bytes[i + 1] == lt: depth += 1; i += 2; continue
            case gt where bytes[i + 1] == gt:
                depth -= 1; i += 2
                if depth == 0 { return open..<i }
                continue
            case lt: // A hex string.
                while i < bytes.count, bytes[i] != gt { i += 1 }
            case UInt8(ascii: "("): // A literal string: nested parentheses, escapes.
                var level = 0
                while i < bytes.count {
                    if bytes[i] == UInt8(ascii: "\\") { i += 2; continue }
                    if bytes[i] == UInt8(ascii: "(") { level += 1 }
                    if bytes[i] == UInt8(ascii: ")") { level -= 1; if level == 0 { break } }
                    i += 1
                }
            default: break
            }
            i += 1
        }
        return nil
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    /// The XMP packet: PDF/A-2b, and the file's title, creator, producer
    /// and dates as its information dictionary has them, and its author,
    /// subject and keywords where it has those (PDF/A wants every one of
    /// them in both, the same: `dc:creator`, `dc:description`, `pdf:Keywords`).
    static func xmp(title: String, creator: String, producer: String, created: String, modified: String,
                    author: String? = nil, subject: String? = nil, keywords: String? = nil) -> String {
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        return """
        <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:pdf="http://ns.adobe.com/pdf/1.3/">
           <pdfaid:part>2</pdfaid:part>
           <pdfaid:conformance>B</pdfaid:conformance>
           <dc:format>application/pdf</dc:format>
           <dc:title><rdf:Alt><rdf:li xml:lang="x-default">\(escaped(title))</rdf:li></rdf:Alt></dc:title>
        \(author.map { "   <dc:creator><rdf:Seq><rdf:li>\(escaped($0))</rdf:li></rdf:Seq></dc:creator>\n" } ?? "")\
        \(subject.map { "   <dc:description><rdf:Alt><rdf:li xml:lang=\"x-default\">\(escaped($0))</rdf:li></rdf:Alt></dc:description>\n" } ?? "")\
        \(keywords.map { "   <pdf:Keywords>\(escaped($0))</pdf:Keywords>\n" } ?? "")\
           <xmp:CreatorTool>\(escaped(creator))</xmp:CreatorTool>
           <xmp:CreateDate>\(created)</xmp:CreateDate>
           <xmp:ModifyDate>\(modified)</xmp:ModifyDate>
           <pdf:Producer>\(escaped(producer))</pdf:Producer>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
    }

    /// A PDF date ("D:20261126162126Z00'00'", "D:20261126162126+01'00'") as
    /// XMP writes it ("2026-11-26T16:21:26Z", "…+01:00").
    static func isoDate(_ pdf: String) -> String? {
        var text = Substring(pdf)
        if text.hasPrefix("D:") { text = text.dropFirst(2) }
        let digits = Array(text.prefix(14))
        guard digits.count == 14, digits.allSatisfy(\.isNumber) else { return nil }
        let s = String(digits)
        func part(_ from: Int, _ count: Int) -> String {
            String(s[s.index(s.startIndex, offsetBy: from)..<s.index(s.startIndex, offsetBy: from + count)])
        }
        let base = "\(part(0, 4))-\(part(4, 2))-\(part(6, 2))T\(part(8, 2)):\(part(10, 2)):\(part(12, 2))"
        let zone = text.dropFirst(14)
        guard let sign = zone.first else { return base }
        if sign == "Z" { return base + "Z" }
        guard sign == "+" || sign == "-" else { return nil }
        let numbers = zone.dropFirst().filter(\.isNumber)
        guard numbers.count >= 4 else { return nil }
        return base + "\(sign)\(numbers.prefix(2)):\(numbers.dropFirst(2).prefix(2))"
    }

    // MARK: Checking

    /// What in `data` breaks the rules of PDF/A-2b checked here, in words a
    /// test can show. Empty when none is broken.
    static func problems(in data: Data) -> [String] {
        var found: [String] = []
        let bytes = [UInt8](data)
        let raw = String(decoding: bytes, as: UTF8.self)

        // The header, then a comment of at least four bytes above 127.
        let header = Array(bytes.prefix(20))
        if !(String(decoding: header.prefix(7), as: UTF8.self) == "%PDF-1." && header.count > 9
             && (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(header[7]) && header[8] == UInt8(ascii: "\n")
             && header[9] == UInt8(ascii: "%") && header.dropFirst(10).prefix(4).allSatisfy({ $0 > 127 })) {
            found.append("header")
        }
        // Nothing after the last end-of-file marker but one line ending.
        if let eof = raw.range(of: "%%EOF", options: .backwards),
           !["", "\n", "\r\n", "\r"].contains(String(raw[eof.upperBound...])) { found.append("after end of file") }
        for forbidden in ["/Encrypt", "/JavaScript", "/EmbeddedFiles", "/Launch", "/LZWDecode", "/Interpolate true"]
        where raw.contains(forbidden) { found.append("contains \(forbidden)") }
        if let trailer = raw.range(of: "trailer", options: .backwards), !raw[trailer.upperBound...].contains("/ID") {
            found.append("no file identifier")
        }

        guard let document = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init),
              let catalog = document.catalog else { return found + ["does not open"] }
        if document.isEncrypted { found.append("encrypted") }

        // The sRGB output intent with its colour profile.
        var intents: CGPDFArrayRef?
        var intentFound = false
        if CGPDFDictionaryGetArray(catalog, "OutputIntents", &intents), let intents {
            for index in 0..<CGPDFArrayGetCount(intents) {
                var intent: CGPDFDictionaryRef?
                var profile: CGPDFStreamRef?
                guard CGPDFArrayGetDictionary(intents, index, &intent), let intent, name(intent, "S") == "GTS_PDFA1",
                      CGPDFDictionaryGetStream(intent, "DestOutputProfile", &profile), let profile else { continue }
                var format = CGPDFDataFormat.raw
                if let icc = CGPDFStreamCopyData(profile, &format) as Data?, icc.count > 40,
                   String(decoding: icc[36..<40], as: UTF8.self) == "acsp",
                   String(decoding: icc[16..<20], as: UTF8.self) == "RGB " { intentFound = true }
            }
        }
        if !intentFound { found.append("no sRGB output intent") }

        // Metadata: present, unfiltered, PDF/A-2b, agreeing with the information.
        var metadata: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(catalog, "Metadata", &metadata), let metadata {
            var filter: CGPDFObjectRef?
            if let dictionary = CGPDFStreamGetDictionary(metadata), CGPDFDictionaryGetObject(dictionary, "Filter", &filter) {
                found.append("metadata compressed")
            }
            var format = CGPDFDataFormat.raw
            let xml = (CGPDFStreamCopyData(metadata, &format) as Data?).map { String(decoding: $0, as: UTF8.self) } ?? ""
            if !(xml.contains("<pdfaid:part>2</pdfaid:part>") && xml.contains("<pdfaid:conformance>B</pdfaid:conformance>")) {
                found.append("metadata does not say PDF/A-2b")
            }
            if !XMLParser(data: Data(xml.utf8)).parse() { found.append("metadata is not well-formed") }
            if let info = document.info {
                // Each entry the information has, and where the XMP must say
                // the same: what comes between the two markers.
                let pairs: [(String, String?, String, String)] = [
                    ("Title", text(info, "Title"), "<dc:title><rdf:Alt><rdf:li xml:lang=\"x-default\">", "</rdf:li>"),
                    ("Author", text(info, "Author"), "<dc:creator><rdf:Seq><rdf:li>", "</rdf:li>"),
                    ("Subject", text(info, "Subject"), "<dc:description><rdf:Alt><rdf:li xml:lang=\"x-default\">", "</rdf:li>"),
                    ("Keywords", text(info, "Keywords"), "<pdf:Keywords>", "</pdf:Keywords>"),
                    ("Creator", text(info, "Creator"), "<xmp:CreatorTool>", "</xmp:CreatorTool>"),
                    ("Producer", text(info, "Producer"), "<pdf:Producer>", "</pdf:Producer>"),
                    ("CreationDate", text(info, "CreationDate").flatMap(isoDate), "<xmp:CreateDate>", "</xmp:CreateDate>"),
                    ("ModDate", text(info, "ModDate").flatMap(isoDate), "<xmp:ModifyDate>", "</xmp:ModifyDate>"),
                ]
                for (key, value, tag, closing) in pairs {
                    guard let value else { continue }
                    let inXMP = xml.range(of: tag).flatMap { start in
                        xml.range(of: closing, range: start.upperBound..<xml.endIndex).map { String(xml[start.upperBound..<$0.lowerBound]) }
                    }
                    let unescaped = inXMP?.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                        .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
                    if unescaped != value { found.append("metadata and information differ on \(key)") }
                }
            }
        } else {
            found.append("no metadata")
        }

        // Every page: fonts embedded, no annotation without an appearance it prints.
        for number in 1...max(1, document.numberOfPages) {
            guard let page = document.page(at: number)?.dictionary else { continue }
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(page, "Resources", &resources), let resources,
               !fontsEmbedded(in: resources, depth: 0) { found.append("page \(number): a font is not embedded") }
            var annotations: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(page, "Annots", &annotations), let annotations {
                for index in 0..<CGPDFArrayGetCount(annotations) {
                    var annotation: CGPDFDictionaryRef?
                    var flags: CGPDFInteger = 0
                    var appearance: CGPDFDictionaryRef?
                    guard CGPDFArrayGetDictionary(annotations, index, &annotation), let annotation else { continue }
                    let prints = CGPDFDictionaryGetInteger(annotation, "F", &flags) && flags & 4 != 0
                    if !prints || !CGPDFDictionaryGetDictionary(annotation, "AP", &appearance) {
                        found.append("page \(number): an annotation without a printed appearance")
                    }
                }
            }
        }
        return found
    }

    /// Every font in `resources`, and in its forms', carries its program.
    private static func fontsEmbedded(in resources: CGPDFDictionaryRef, depth: Int) -> Bool {
        guard depth < 8 else { return true }
        var embedded = true
        var fonts: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts {
            CGPDFDictionaryApplyBlock(fonts, { _, object, _ in
                var font: CGPDFDictionaryRef?
                guard CGPDFObjectGetValue(object, .dictionary, &font), let font else { return true }
                if name(font, "Subtype") == "Type3" { return true }
                var descriptorOwner = font
                var descendants: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(font, "DescendantFonts", &descendants), let descendants {
                    var first: CGPDFDictionaryRef?
                    if CGPDFArrayGetDictionary(descendants, 0, &first), let first { descriptorOwner = first }
                }
                var descriptor: CGPDFDictionaryRef?
                var program: CGPDFStreamRef?
                guard CGPDFDictionaryGetDictionary(descriptorOwner, "FontDescriptor", &descriptor), let descriptor,
                      CGPDFDictionaryGetStream(descriptor, "FontFile", &program)
                        || CGPDFDictionaryGetStream(descriptor, "FontFile2", &program)
                        || CGPDFDictionaryGetStream(descriptor, "FontFile3", &program) else {
                    embedded = false
                    return false
                }
                return true
            }, nil)
        }
        var objects: CGPDFDictionaryRef?
        if embedded, CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects {
            CGPDFDictionaryApplyBlock(objects, { _, object, _ in
                var stream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                      let dictionary = CGPDFStreamGetDictionary(stream), name(dictionary, "Subtype") == "Form" else { return true }
                var inner: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(dictionary, "Resources", &inner), let inner,
                   !fontsEmbedded(in: inner, depth: depth + 1) {
                    embedded = false
                    return false
                }
                return true
            }, nil)
        }
        return embedded
    }

    // MARK: Values

    private static func name(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, key, &value), let value else { return nil }
        return String(cString: value)
    }

    private static func text(_ dictionary: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dictionary, key, &value), let value,
              let string = CGPDFStringCopyTextString(value) else { return nil }
        return string as String
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func lastMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
