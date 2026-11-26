import Foundation

/// What was typed into the web page sheet's address field, as an address to
/// open, and what a saved page is called.
///
/// Only web pages: http and https. Something typed without a scheme opens
/// over https. Nothing typed is ever sent to a search engine: text that is
/// not an address is refused, so it never leaves the device.
public enum WebAddress {
    /// The schemes a page may be opened or followed to.
    public static let schemes: Set<String> = ["http", "https"]

    /// The address to open for `typed`, or nil when it is not one.
    public static func url(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let withScheme: String
        if let colon = text.firstIndex(of: ":"), text[text.index(after: colon)...].hasPrefix("//") {
            withScheme = text
        } else if text.contains(":"), !looksLikeHostAndPort(text) {
            // `mailto:`, `javascript:` and the like: not a web page.
            return nil
        } else {
            withScheme = "https://" + text
        }
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(), schemes.contains(scheme),
              let host = components.host, isHost(host) else { return nil }
        return components.url
    }

    /// Whether a link may be followed in the sheet: a web page, nothing else.
    public static func isWebPage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return schemes.contains(scheme)
    }

    /// The saved document's name: the page's own title, else its host, else
    /// nil (the caller names it in the person's language).
    public static func documentName(title: String?, url: URL?) -> String? {
        let cleaned = (title ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !cleaned.isEmpty { return String(cleaned.prefix(120)) }
        if let host = url?.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return nil
    }

    /// `localhost:8080` or `example.com:443/path`: a host and a port, not a scheme.
    private static func looksLikeHostAndPort(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: ":") else { return false }
        let after = text[text.index(after: colon)...]
        let port = after.prefix { $0.isNumber }
        return !port.isEmpty && (port.count == after.count || after.dropFirst(port.count).first == "/")
    }

    /// A name a page can be at: has a dot (`example.com`, `10.0.0.2`),
    /// is `localhost`, or is an IPv6 address.
    private static func isHost(_ host: String) -> Bool {
        guard !host.isEmpty, !host.hasPrefix("."), !host.hasSuffix(".") else { return false }
        return host.contains(".") || host.lowercased() == "localhost" || host.contains(":")
    }
}
