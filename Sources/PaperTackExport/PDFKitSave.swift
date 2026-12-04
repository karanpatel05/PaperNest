import Foundation
import PDFKit

/// Saving a PDF whose description (title, author, subject, keywords, creator,
/// dates) was set on the document in memory, so that the description is in
/// the file on every OS.
///
/// **Why.** iOS 27.0's PDFKit writes no description set on a document it
/// **opened from a file**: after `documentAttributes` is set,
/// `dataRepresentation()`, `write(to:)` and both with options all write the
/// Info it read, or one holding only its own Producer (measured on the iOS
/// 27.0 simulator, 2026-12-04). A fresh `PDFDocument()` keeps what it is
/// given, and the Mac's PDFKit keeps it either way. It also keeps an Info it
/// **read**, encrypted again or not. So the document is written plainly; the description is
/// added to those bytes when it is not already there (`PDFInfoUpdate`); and
/// when a password or limits are asked for, that file is opened again and
/// written encrypted, which keeps the Info it read.
///
/// On the Mac the description is already in PDFKit's bytes, so nothing is
/// added and the file is what PDFKit wrote.
enum PDFKitSave {
    /// A document's description as PDFKit reports it, keyed for setting.
    static func attributes(of document: PDFDocument) -> [PDFDocumentAttribute: Any] {
        var attributes: [PDFDocumentAttribute: Any] = [:]
        for (key, value) in document.documentAttributes ?? [:] {
            if let key = key as? PDFDocumentAttribute { attributes[key] = value }
            else if let key = key as? String { attributes[PDFDocumentAttribute(rawValue: key)] = value }
        }
        return attributes
    }

    /// `document` as PDF bytes with `attributes` as its description, or
    /// nil when PDFKit wrote nothing. Unencrypted.
    static func data(of document: PDFDocument, attributes: [PDFDocumentAttribute: Any]?) -> Data? {
        if let attributes { document.documentAttributes = attributes }
        guard let plain = document.dataRepresentation() else { return nil }
        guard let attributes else { return plain }
        return PDFInfoUpdate.ensuring(attributes, in: plain)
    }

    /// Writes `document` to `url` with `options` (a password, limits, or
    /// none), its description `attributes` kept. False when PDFKit could not
    /// write it. Call with the PDFKit annotation lock held, after the form's
    /// button names are restored (`PDFForm.restoreButtonNames`), as for any
    /// PDFKit save here.
    static func write(_ document: PDFDocument, attributes: [PDFDocumentAttribute: Any]?, to url: URL,
                      options: [PDFDocumentWriteOption: Any]) -> Bool {
        guard let attributes else { return document.write(to: url, withOptions: options) }
        guard let plain = data(of: document, attributes: attributes) else { return false }
        if options.isEmpty {
            return (try? plain.write(to: url, options: .atomic)) != nil
        }
        // Encrypted from the file just made, so its Info is one PDFKit read.
        guard let reopened = PDFDocument(data: plain) else { return false }
        PDFForm.restoreButtonNames(in: reopened)
        return reopened.write(to: url, withOptions: options)
    }
}

/// Adds an Info dictionary to a finished PDF as an incremental update: the
/// file as it is, then one Info object, a cross-reference section for it and
/// a trailer pointing at it and at the section before (PDF 1.7, 7.5.6). Only
/// for a file that is not encrypted and ends in a classic cross-reference
/// table and trailer, which is what PDFKit writes; anything else is left as
/// it is.
enum PDFInfoUpdate {
    /// `data` with the description in `attributes`, added only when reading
    /// `data` back does not already give it.
    static func ensuring(_ attributes: [PDFDocumentAttribute: Any], in data: Data) -> Data {
        let wanted = entries(attributes)
        guard !wanted.isEmpty else { return data }
        if let written = PDFDocument(data: data), carries(attributes, written.documentAttributes ?? [:]) { return data }
        return appending(wanted, to: data) ?? data
    }

    /// Whether `found` already holds the description's words.
    static func carries(_ wanted: [PDFDocumentAttribute: Any], _ found: [AnyHashable: Any]) -> Bool {
        for key in [PDFDocumentAttribute.titleAttribute, .authorAttribute, .subjectAttribute, .creatorAttribute,
                    .keywordsAttribute] {
            guard let value = text(wanted[key]), !value.isEmpty else { continue }
            if text(found[key]) != value { return false }
        }
        return true
    }

    /// The Info's entries, in a fixed order, as PDF objects.
    static func entries(_ attributes: [PDFDocumentAttribute: Any]) -> [(String, String)] {
        var entries: [(String, String)] = []
        let texts: [(PDFDocumentAttribute, String)] = [(.titleAttribute, "Title"), (.authorAttribute, "Author"),
                                                       (.subjectAttribute, "Subject"), (.keywordsAttribute, "Keywords"),
                                                       (.creatorAttribute, "Creator")]
        for (key, name) in texts {
            if let value = text(attributes[key]), !value.isEmpty { entries.append((name, textString(value))) }
        }
        for (key, name) in [(PDFDocumentAttribute.creationDateAttribute, "CreationDate"),
                            (PDFDocumentAttribute.modificationDateAttribute, "ModDate")] {
            if let date = attributes[key] as? Date { entries.append((name, dateString(date))) }
        }
        return entries
    }

    /// `entries` added to `data`, or nil when `data` is not a file this can
    /// update safely (encrypted, or not ending in a classic trailer).
    static func appending(_ entries: [(String, String)], to data: Data) -> Data? {
        guard let startxref = lastRange(of: "startxref", in: data, from: data.endIndex),
              let previous = number(after: startxref.upperBound, in: data),
              previous >= 0, previous < data.count,
              data[previous..<min(previous + 4, data.count)].elementsEqual("xref".utf8),
              let trailer = lastRange(of: "trailer", in: data, from: startxref.lowerBound) else { return nil }
        let dictionary = String(decoding: data[trailer.upperBound..<startxref.lowerBound], as: UTF8.self)
        guard !dictionary.contains("/Encrypt"),
              let size = firstMatch(#"/Size\s+(\d+)"#, in: dictionary).flatMap({ Int($0) }),
              let root = firstMatch(#"/Root\s+(\d+\s+\d+\s+R)"#, in: dictionary) else { return nil }
        let identifier = firstMatch(#"/ID\s*(\[[^\]]*\])"#, in: dictionary)

        var update = data
        if update.last != UInt8(ascii: "\n") { update.append(UInt8(ascii: "\n")) }
        let object = size
        let objectOffset = update.count
        let info = entries.map { "/\($0.0) \($0.1)" }.joined(separator: " ")
        update.append(Data("\(object) 0 obj\n<< \(info) >>\nendobj\n".utf8))
        let xrefOffset = update.count
        var tail = "xref\n\(object) 1\n" + String(format: "%010d 00000 n \n", objectOffset)
        tail += "trailer\n<< /Size \(object + 1) /Root \(root) /Info \(object) 0 R /Prev \(previous)"
        if let identifier { tail += " /ID \(identifier)" }
        tail += " >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        update.append(Data(tail.utf8))
        return update
    }

    // MARK: - Pieces

    private static func text(_ value: Any?) -> String? {
        switch value {
        case let string as String: string
        case let strings as [String]: strings.joined(separator: ", ")
        default: nil
        }
    }

    /// A PDF text string in UTF-16BE with its byte-order mark, as hex, so any
    /// character survives without escaping.
    private static func textString(_ text: String) -> String {
        "<FEFF" + text.utf16.map { String(format: "%04X", $0) }.joined() + ">"
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return "(D:\(formatter.string(from: date))Z)"
    }

    private static func lastRange(of word: String, in data: Data, from end: Data.Index) -> Range<Data.Index>? {
        data.range(of: Data(word.utf8), options: .backwards, in: data.startIndex..<end)
    }

    private static func number(after index: Data.Index, in data: Data) -> Int? {
        var cursor = index
        while cursor < data.endIndex, [9, 10, 13, 32].contains(data[cursor]) { cursor += 1 }
        var digits = ""
        while cursor < data.endIndex, (48...57).contains(data[cursor]) {
            digits.append(Character(UnicodeScalar(data[cursor])))
            cursor += 1
        }
        return Int(digits)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
