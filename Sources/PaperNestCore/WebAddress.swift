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

    /// Schemes a download may come from, besides web pages: what a page
    /// makes itself (`blob:`) or carries inline (`data:`). Never navigated to.
    public static let downloadSchemes: Set<String> = ["http", "https", "blob", "data"]

    /// Whether a link marked as a download may be fetched.
    public static func mayDownload(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return downloadSchemes.contains(scheme)
    }

    /// Whether a response's `Content-Disposition` asks for it to be saved,
    /// not shown: `attachment`, in any case, before any parameters.
    public static func isAttachment(_ contentDisposition: String?) -> Bool {
        guard let value = contentDisposition else { return false }
        let kind = value.split(separator: ";", maxSplits: 1).first.map(String.init) ?? value
        return kind.trimmingCharacters(in: .whitespaces).lowercased() == "attachment"
    }

    /// A downloaded file's name, safe to keep: the server's suggestion with
    /// any folders taken off, no control characters, no leading dots or
    /// spaces, and 120 characters at most with its extension kept. Nil when
    /// nothing is left (the caller names it in the person's language).
    public static func downloadFilename(_ suggested: String) -> String? {
        let lastPart = suggested.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        var name = String(lastPart.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
            .map(Character.init))
        name = String(name.drop { $0 == "." || $0.isWhitespace })
        name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        guard name.count > 120 else { return name }
        let ext = (name as NSString).pathExtension
        let keep = ext.isEmpty || ext.count > 10 ? "" : "." + ext
        let stem = keep.isEmpty ? name : String(name.dropLast(keep.count))
        return String(stem.prefix(120 - keep.count)) + keep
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
