import CoreGraphics
import Foundation
import PaperNestCore

/// The files a PDF carries, read with Core Graphics: the PDF's embedded files
/// (`/Names /EmbeddedFiles`, a name tree) and the file attachments on its
/// pages (`/Subtype /FileAttachment`, a paperclip or pushpin).
///
/// Only a file the PDF holds is listed. A file specification that only names
/// a file somewhere else (no `/EF`) cannot be opened from here and is left
/// out. Everything in a PDF is untrusted: names are made safe
/// (`PDFAttachment.safeName`), the name tree is walked with a depth limit and
/// a guard against loops, and nothing is decompressed until it is asked for,
/// and then only within `maximumBytes`.
enum PDFAttachmentReader {
    /// One file as the PDF describes it, before it is tied to a document.
    struct Entry: Equatable, Sendable {
        var name: String
        var description: String?
        var size: Int?
        var modified: Date?
        var mimeType: String?
    }

    /// The largest attachment opened, in bytes, compressed or not.
    static let maximumBytes = 256 * 1024 * 1024

    enum Failure: Error, Equatable {
        case notFound
        case unreadable
        case tooLarge
    }

    // MARK: Listing

    /// The PDF's embedded files, in the order its name tree lists them.
    static func embedded(in document: CGPDFDocument) -> [Entry] {
        embeddedSpecs(in: document).compactMap(entry)
    }

    /// The file attachments on `page`, in the page's own order.
    static func onPage(_ page: CGPDFPage) -> [Entry] {
        pageSpecs(on: page).compactMap { spec, annotation in
            guard var entry = entry(spec) else { return nil }
            if entry.description == nil {
                entry.description = text(annotation, "Contents")?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
            }
            return entry
        }
    }

    // MARK: Reading

    /// The bytes of the attachment at `locator`, decompressed.
    static func data(at locator: PDFAttachment.Locator, in document: CGPDFDocument) throws -> Data {
        let spec: CGPDFDictionaryRef
        switch locator {
        case .embedded(let index):
            let specs = embeddedSpecs(in: document)
            guard specs.indices.contains(index) else { throw Failure.notFound }
            spec = specs[index]
        case .annotation(let pageIndex, let index):
            guard pageIndex >= 0, let page = document.page(at: pageIndex + 1) else { throw Failure.notFound }
            let specs = pageSpecs(on: page)
            guard specs.indices.contains(index) else { throw Failure.notFound }
            spec = specs[index].spec
        }
        guard let stream = embeddedStream(spec) else { throw Failure.notFound }
        // Both numbers are the file's word, checked before anything is
        // inflated into memory.
        if let stored = streamDictionary(stream).flatMap({ integer($0, "Length") }), stored > maximumBytes {
            throw Failure.tooLarge
        }
        if let declared = declaredSize(stream), declared > maximumBytes { throw Failure.tooLarge }
        var format = CGPDFDataFormat.raw
        guard let copied = CGPDFStreamCopyData(stream, &format), format == .raw else { throw Failure.unreadable }
        let data = copied as Data
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        return data
    }

    // MARK: File specifications

    /// Every file specification in the embedded files name tree that holds
    /// a file, in order.
    private static func embeddedSpecs(in document: CGPDFDocument) -> [CGPDFDictionaryRef] {
        guard let catalog = document.catalog else { return [] }
        var names: CGPDFDictionaryRef?
        var tree: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
              CGPDFDictionaryGetDictionary(names, "EmbeddedFiles", &tree), let tree else { return [] }
        var specs: [CGPDFDictionaryRef] = []
        var seen: Set<Int> = []
        collect(tree, depth: 0, seen: &seen, into: &specs)
        return specs
    }

    /// A name tree node: its `/Names` pairs, then its `/Kids` in turn.
    private static func collect(_ node: CGPDFDictionaryRef, depth: Int, seen: inout Set<Int>,
                                into specs: inout [CGPDFDictionaryRef]) {
        // A node met twice is a loop in the tree: its address says so.
        guard depth < 32, seen.insert(unsafeBitCast(node, to: Int.self)).inserted, specs.count < 10_000 else { return }
        var pairs: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(node, "Names", &pairs), let pairs {
            let count = CGPDFArrayGetCount(pairs)
            var index = 1
            while index < count {
                var spec: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(pairs, index, &spec), let spec, embeddedStream(spec) != nil {
                    specs.append(spec)
                }
                index += 2
            }
        }
        var kids: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(node, "Kids", &kids), let kids {
            for index in 0..<CGPDFArrayGetCount(kids) {
                var kid: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(kids, index, &kid), let kid {
                    collect(kid, depth: depth + 1, seen: &seen, into: &specs)
                }
            }
        }
    }

    /// The file attachment annotations on `page` that hold a file.
    private static func pageSpecs(on page: CGPDFPage) -> [(spec: CGPDFDictionaryRef, annotation: CGPDFDictionaryRef)] {
        guard let dictionary = page.dictionary else { return [] }
        var list: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &list), let list else { return [] }
        var found: [(CGPDFDictionaryRef, CGPDFDictionaryRef)] = []
        for index in 0..<CGPDFArrayGetCount(list) {
            var annotation: CGPDFDictionaryRef?
            var spec: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(list, index, &annotation), let annotation,
                  name(annotation, "Subtype") == "FileAttachment",
                  CGPDFDictionaryGetDictionary(annotation, "FS", &spec), let spec,
                  embeddedStream(spec) != nil else { continue }
            found.append((spec, annotation))
        }
        return found
    }

    /// What a file specification says about its file. Nil when it holds none.
    private static func entry(_ spec: CGPDFDictionaryRef) -> Entry? {
        guard let stream = embeddedStream(spec) else { return nil }
        let raw = text(spec, "UF") ?? text(spec, "F")
        let parameters = streamDictionary(stream).flatMap { dictionary($0, "Params") }
        return Entry(name: PDFAttachment.safeName(raw),
                     description: text(spec, "Desc")?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                     size: declaredSize(stream),
                     modified: parameters.flatMap { text($0, "ModDate") ?? text($0, "CreationDate") }
                        .flatMap(PDFNotesReader.date),
                     mimeType: streamDictionary(stream).flatMap { name($0, "Subtype") }?.nilIfEmpty)
    }

    /// The stream holding a specification's file: `/EF /UF`, else `/EF /F`.
    private static func embeddedStream(_ spec: CGPDFDictionaryRef) -> CGPDFStreamRef? {
        guard let files = dictionary(spec, "EF") else { return nil }
        var stream: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(files, "UF", &stream), let stream { return stream }
        if CGPDFDictionaryGetStream(files, "F", &stream), let stream { return stream }
        return nil
    }

    private static func declaredSize(_ stream: CGPDFStreamRef) -> Int? {
        guard let parameters = streamDictionary(stream).flatMap({ dictionary($0, "Params") }),
              let size = integer(parameters, "Size"), size >= 0 else { return nil }
        return size
    }

    // MARK: Values

    private static func streamDictionary(_ stream: CGPDFStreamRef) -> CGPDFDictionaryRef? {
        CGPDFStreamGetDictionary(stream)
    }

    private static func dictionary(_ dictionary: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, key, &value) else { return nil }
        return value
    }

    private static func integer(_ dictionary: CGPDFDictionaryRef, _ key: String) -> Int? {
        var value: CGPDFInteger = 0
        guard CGPDFDictionaryGetInteger(dictionary, key, &value) else { return nil }
        return Int(value)
    }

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
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
