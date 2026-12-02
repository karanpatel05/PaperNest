import CoreGraphics
import Foundation

/// Where marks someone linked lead: select ink, a text box or a picture with
/// the lasso, link it to a page or a web address, and tap its badge to go.
///
/// Stored on each `PageObject` it belongs to, so moving, resizing, copying,
/// undoing and syncing a mark carry its link with the mark.
public struct MarkLink: Hashable, Codable, Sendable {
    /// Marks linked in one go share this and show one badge between them.
    /// A copy of them gets a group of its own (`SelectionEdits.copies`), so a
    /// pasted copy has its own badge rather than one stretched over both.
    public var group: String
    /// A page of any document, or an address outside the library. A page is
    /// found by its id alone when the link is followed, wherever it now is.
    public var target: PageLink.Target

    public init(group: String = UUID().uuidString, target: PageLink.Target) {
        self.group = group
        self.target = target
    }

    /// The longest address a link keeps. Longer is not something a person
    /// typed, and a synced record has a size limit.
    public static let maximumAddressLength = 2_048

    /// The address someone typed, made into one PaperTack will follow, or nil.
    ///
    /// "example.com" means the web page: an address with no scheme is taken
    /// as `https`. Only the kinds a reader expects a link to open are kept
    /// (`PageLink.opens`), and a web address must name a host.
    public static func webAddress(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maximumAddressLength,
              !text.contains(where: { $0.isWhitespace }) else { return nil }
        let lowered = text.lowercased()
        let hasScheme = lowered.contains("://") || lowered.hasPrefix("mailto:") || lowered.hasPrefix("tel:")
        guard let url = URL(string: hasScheme ? text : "https://" + text), isFollowable(url) else { return nil }
        return url
    }

    /// Whether a stored address is one PaperTack will open: checked again
    /// when a link is followed, because a synced link was typed elsewhere.
    public static func isFollowable(_ url: URL) -> Bool {
        guard PageLink.opens(url), url.absoluteString.count <= maximumAddressLength else { return false }
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard let host = url.host, !host.isEmpty else { return false }
            return true
        default:
            // mailto: and tel: carry their address after the colon.
            return !url.absoluteString.drop(while: { $0 != ":" }).dropFirst().isEmpty
        }
    }

    // A readable, stable form for the store and for sync:
    // {"group": …, "page": …} or {"group": …, "url": …}.
    private enum CodingKeys: String, CodingKey { case group, page, url }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        group = try values.decode(String.self, forKey: .group)
        if let page = try values.decodeIfPresent(String.self, forKey: .page) {
            target = .page(PageID(rawValue: page))
        } else if let address = try values.decodeIfPresent(String.self, forKey: .url),
                  let url = URL(string: address) {
            target = .url(url)
        } else {
            throw DecodingError.dataCorruptedError(forKey: .url, in: values,
                                                   debugDescription: "A link to something this build does not know")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(group, forKey: .group)
        switch target {
        case .page(let id): try values.encode(id.rawValue, forKey: .page)
        case .url(let url): try values.encode(url.absoluteString, forKey: .url)
        }
    }
}

extension MarkLink {
    /// One badge's worth of linked marks on a page: the link and where its
    /// marks are drawn together, in source points.
    public struct Placement: Hashable, Sendable {
        public var link: MarkLink
        public var bounds: CGRect
    }

    /// The linked groups among `objects`, each with the union of its marks'
    /// drawn bounds, in paint order of each group's lowest mark. Marks that
    /// are never drawn (a private comment) do not count.
    public static func placements(in objects: [PageObject]) -> [Placement] {
        var order: [String] = []
        var found: [String: Placement] = [:]
        for object in objects.sorted(by: { ($0.zKey, $0.id.rawValue) < ($1.zKey, $1.id.rawValue) }) {
            guard let link = object.link, let bounds = object.drawnSourceBounds,
                  !bounds.isNull, !bounds.isInfinite else { continue }
            if var placement = found[link.group] {
                placement.bounds = placement.bounds.union(bounds)
                found[link.group] = placement
            } else {
                order.append(link.group)
                found[link.group] = Placement(link: link, bounds: bounds)
            }
        }
        return order.compactMap { found[$0] }
    }
}
