import Foundation

/// A document's description as a PDF carries it, Acrobat's Document
/// Properties → Description: its title, author, subject and keywords.
///
/// Set by the person in Document Properties, kept with the document, synced
/// with it, and written into every PDF exported from it. A value not set is
/// nil (keywords: empty), and an export then does what it did before: the
/// file is titled with the document's name, and a PDF handed back whole keeps
/// its own description.
public struct DocumentInfo: Hashable, Codable, Sendable {
    public var title: String?
    public var author: String?
    public var subject: String?
    public var keywords: [String]

    /// Trimmed: a blank value is not set, and blank or repeated keywords are
    /// dropped, the first of each kept in order.
    public init(title: String? = nil, author: String? = nil, subject: String? = nil, keywords: [String] = []) {
        self.title = Self.clean(title)
        self.author = Self.clean(author)
        self.subject = Self.clean(subject)
        var seen = Set<String>()
        self.keywords = keywords.compactMap { Self.clean($0.replacingOccurrences(of: ",", with: " ")) }
            .filter { seen.insert($0.lowercased()).inserted }
    }

    public var isEmpty: Bool { title == nil && author == nil && subject == nil && keywords.isEmpty }

    /// The keywords on one line, as a PDF's `Keywords` holds them.
    public var keywordLine: String? { keywords.isEmpty ? nil : keywords.joined(separator: ", ") }

    /// The keywords in a typed or stored line, split at commas and semicolons.
    public static func keywords(from line: String?) -> [String] {
        (line ?? "").split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)
    }

    /// One line, its runs of white space each a single space; nil when that
    /// leaves nothing.
    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let line = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : line
    }
}
