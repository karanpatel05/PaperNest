import Foundation

/// What a Wi-Fi transfer's QR code carries: the address the device answers
/// at, with the code as its fragment (`http://192.168.1.20:51234/#482913`).
///
/// Scanning saves the typing; it is not another way in. A fragment stays in
/// the browser: it is not part of the request, so it is in no request line,
/// no `Referer` and no proxy's log. The page reads it, takes it out of the
/// address bar and sends it to `/login` as if it had been typed, so the same
/// check answers it (`TransferAccess`): the same count of wrong codes, the
/// same lockouts, the same session token. Whoever can see the QR code can
/// see the code beside it, so the picture tells nobody anything new.
public enum TransferLink {
    /// The link for `address` (`http://host:port`, as the transfer shows it)
    /// and `code`. Nil unless the address is plain HTTP to a host on the
    /// local network with nothing after it, and the code is digits: a QR
    /// code never sends a camera anywhere else.
    public static func link(address: String, code: String) -> String? {
        guard !code.isEmpty, code.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
              let parts = URLComponents(string: address), parts.scheme == "http",
              let host = parts.host, LocalNetwork.isLocal(host),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        let base = address.hasSuffix("/") ? String(address.dropLast()) : address
        return base + "/#" + code
    }

    /// The code `link` carries, if it carries one: what the page sends.
    public static func code(in link: String) -> String? {
        guard let fragment = URLComponents(string: link)?.fragment, !fragment.isEmpty,
              fragment.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return fragment
    }
}
