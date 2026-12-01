import CoreGraphics
import Foundation
import PDFKit

/// What a PDF says about itself: the description, the dates, the version and
/// the security that Acrobat Reader shows in Document Properties.
///
/// Read from the original's bytes each time; nothing is stored. A value the
/// file does not give, or gives as blank, is nil.
public struct PDFProperties: Hashable, Sendable {
    public var title: String?
    public var author: String?
    public var subject: String?
    public var keywords: [String]
    /// The application that made the document (the PDF's `Creator`).
    public var creator: String?
    /// The software that wrote the PDF (its `Producer`).
    public var producer: String?
    public var created: Date?
    public var modified: Date?
    /// "1.7", "2.0".
    public var version: String
    public var pageCount: Int
    /// The first page's media box, in points.
    public var firstPageSize: CGSize?
    /// Whether the file is encrypted: with a password to open it, or with
    /// limits on what may be done with it.
    public var isEncrypted: Bool
    public var allowsCopying: Bool
    public var allowsPrinting: Bool

    public init(title: String? = nil, author: String? = nil, subject: String? = nil, keywords: [String] = [],
                creator: String? = nil, producer: String? = nil, created: Date? = nil, modified: Date? = nil,
                version: String, pageCount: Int, firstPageSize: CGSize? = nil, isEncrypted: Bool = false,
                allowsCopying: Bool = true, allowsPrinting: Bool = true) {
        self.title = title
        self.author = author
        self.subject = subject
        self.keywords = keywords
        self.creator = creator
        self.producer = producer
        self.created = created
        self.modified = modified
        self.version = version
        self.pageCount = pageCount
        self.firstPageSize = firstPageSize
        self.isEncrypted = isEncrypted
        self.allowsCopying = allowsCopying
        self.allowsPrinting = allowsPrinting
    }

    /// The properties of the PDF in `data`, or nil when it is not a PDF that
    /// opens. One that needs a password to open gives what it can: its
    /// version, and that it is encrypted.
    public static func read(_ data: Data) -> PDFProperties? {
        guard let document = PDFDocument(data: data) else { return nil }
        let version = "\(document.majorVersion).\(document.minorVersion)"
        guard !document.isLocked else {
            return PDFProperties(version: version, pageCount: document.pageCount, isEncrypted: true,
                                 allowsCopying: false, allowsPrinting: false)
        }
        let attributes = document.documentAttributes ?? [:]
        /// The value on one line: a producer often holds a line break and
        /// padding ("iOS Version 27.0 (Build …)\n    Quartz PDFContext").
        func text(_ key: PDFDocumentAttribute) -> String? {
            guard let value = attributes[key] as? String else { return nil }
            let line = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return line.isEmpty ? nil : line
        }
        var keywords: [String]
        switch attributes[PDFDocumentAttribute.keywordsAttribute] {
        case let list as [String]: keywords = list
        case let line as String: keywords = line.split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)
        default: keywords = []
        }
        keywords = keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return PDFProperties(
            title: text(.titleAttribute), author: text(.authorAttribute), subject: text(.subjectAttribute),
            keywords: keywords, creator: text(.creatorAttribute), producer: text(.producerAttribute),
            created: attributes[PDFDocumentAttribute.creationDateAttribute] as? Date,
            modified: attributes[PDFDocumentAttribute.modificationDateAttribute] as? Date,
            version: version, pageCount: document.pageCount,
            firstPageSize: document.page(at: 0).map { $0.bounds(for: .mediaBox).size },
            isEncrypted: document.isEncrypted,
            allowsCopying: document.allowsCopying, allowsPrinting: document.allowsPrinting)
    }
}
