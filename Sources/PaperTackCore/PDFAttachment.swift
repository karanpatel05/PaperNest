import Foundation

/// A file carried inside one of a document's original PDFs: the spreadsheet
/// behind a report, the original Word file, an invoice's XML. Acrobat lists
/// them in its Attachments panel; so does PaperTack.
///
/// Nothing about an attachment is stored in the library. It is read from the
/// original each time, which is kept byte for byte, so it can never drift
/// from the file that carries it.
public struct PDFAttachment: Identifiable, Hashable, Sendable {
    /// Where the file is attached.
    public enum Place: Hashable, Sendable {
        /// To the PDF itself (its embedded files).
        case file
        /// To a page, as a paperclip or pushpin on it: that page in this
        /// document, and its number here, counted from 1.
        case page(PageID, number: Int)
    }

    /// Where to find it again in the original.
    public enum Locator: Hashable, Sendable {
        /// The nth file in the PDF's embedded files, counted from 0 in the
        /// order the file lists them.
        case embedded(index: Int)
        /// The nth file attachment on the PDF's page `pageIndex` (from 0),
        /// counted from 0 in the page's own order.
        case annotation(pageIndex: Int, index: Int)
    }

    /// Stable for one document: its original, and where in it.
    public var id: String
    public var asset: AssetID
    /// The original PDF's own name, for a document made of several files.
    public var source: String?
    /// A name safe to give a file of its own (`safeName`).
    public var name: String
    public var description: String?
    /// The size the PDF declares for it, which the file may not keep to.
    public var size: Int?
    public var modified: Date?
    /// Its type as the PDF names it ("text/csv"), when it does.
    public var mimeType: String?
    public var place: Place
    public var locator: Locator
    /// Whether the original's author allows its contents to be taken out
    /// (`DocumentPermissions.allowsCopying`). An attached file is contents.
    public var mayCopy: Bool

    public init(id: String, asset: AssetID, source: String? = nil, name: String, description: String? = nil,
                size: Int? = nil, modified: Date? = nil, mimeType: String? = nil, place: Place, locator: Locator,
                mayCopy: Bool = true) {
        self.id = id
        self.asset = asset
        self.source = source
        self.name = name
        self.description = description
        self.size = size
        self.modified = modified
        self.mimeType = mimeType
        self.place = place
        self.locator = locator
        self.mayCopy = mayCopy
    }

    /// The most characters kept of a name.
    public static let maximumNameLength = 120

    /// A PDF's name for a file, made safe to write as a file's own name: the
    /// last part of any path it carries, without control characters or
    /// leading dots, cut to `maximumNameLength` with its extension kept, and
    /// "Attachment" when nothing is left. A name in a PDF is untrusted: it can
    /// say "../../etc/passwd".
    public static func safeName(_ raw: String?) -> String {
        let cleaned = (raw ?? "")
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
        var name = String(String.UnicodeScalarView(cleaned.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0 != "\u{0}"
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "Attachment" }
        guard name.count > maximumNameLength else { return name }
        let ext = (name as NSString).pathExtension
        let keep = ext.isEmpty || ext.count > 10 ? "" : "." + ext
        return String(name.prefix(maximumNameLength - keep.count)) + keep
    }
}
