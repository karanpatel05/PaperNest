import Foundation

/// The start of an HTTP request, read strictly: what a Wi-Fi transfer's
/// small server will accept and nothing more. The request line and headers
/// together may be 16 KB at most; a body is sized by `Content-Length` only
/// (chunked bodies are refused); the target is a path from the root.
public struct HTTPRequestHead: Equatable, Sendable {
    public enum Reading: Equatable, Sendable {
        /// More bytes are needed.
        case incomplete
        /// Read; the body starts at `bodyStart` in what was given.
        case complete(HTTPRequestHead, bodyStart: Int)
        /// Answer with this status and close.
        case refused(status: Int)
    }

    public static let maxHeadBytes = 16 * 1024

    public let method: String
    /// The path and query, as sent.
    public let target: String
    /// Header names in lower case.
    public let headers: [String: String]

    public var path: String { String(target.split(separator: "?", maxSplits: 1).first ?? "") }

    /// The query's names and values, percent-decoded.
    public var query: [String: String] {
        guard let mark = target.firstIndex(of: "?") else { return [:] }
        var pairs: [String: String] = [:]
        for part in target[target.index(after: mark)...].split(separator: "&") {
            let pieces = part.split(separator: "=", maxSplits: 1).map {
                String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0)
            }
            if let name = pieces.first { pairs[name] = pieces.count > 1 ? pieces[1] : "" }
        }
        return pairs
    }

    public var contentLength: Int64? { headers["content-length"].flatMap { Int64($0) } }

    /// The `Host` header's name, without its port or brackets.
    public var hostName: String? {
        guard var host = headers["host"]?.lowercased() else { return nil }
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]") else { return nil }
            return String(host[host.index(after: host.startIndex)..<close])
        }
        if let colon = host.lastIndex(of: ":") { host = String(host[..<colon]) }
        return host
    }

    /// The value of the cookie `name`, if sent.
    public func cookie(_ name: String) -> String? {
        for part in (headers["cookie"] ?? "").split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pieces.count == 2, pieces[0] == name { return pieces[1] }
        }
        return nil
    }

    public static func read(_ data: Data) -> Reading {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maxHeadBytes ? .refused(status: 431) : .incomplete
        }
        guard end.lowerBound - data.startIndex <= maxHeadBytes else { return .refused(status: 431) }
        guard let text = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else {
            return .refused(status: 400)
        }
        var lines = text.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard start.count == 3, !start[0].isEmpty, start[0].allSatisfy({ $0.isUppercase && $0.isLetter }),
              start[1].hasPrefix("/"), !start[1].contains(where: { $0.isWhitespace || $0.isNewline }),
              start[2] == "HTTP/1.1" || start[2] == "HTTP/1.0" else { return .refused(status: 400) }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return .refused(status: 400) }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.contains(where: \.isWhitespace) else { return .refused(status: 400) }
            if let earlier = headers[name] {
                // Two differing lengths, or two hosts, are a request smuggled in.
                if name == "content-length" || name == "host", earlier != value { return .refused(status: 400) }
                headers[name] = earlier + ", " + value
            } else {
                headers[name] = value
            }
        }
        if headers["transfer-encoding"] != nil { return .refused(status: 501) }
        if let length = headers["content-length"], Int64(length) == nil || length.hasPrefix("-") || length.hasPrefix("+") {
            return .refused(status: 400)
        }
        return .complete(HTTPRequestHead(method: start[0], target: start[1], headers: headers),
                         bodyStart: end.upperBound - data.startIndex)
    }
}

/// The start of an answer: status line and headers, the connection closed
/// after each one.
public enum HTTPResponseHead {
    public static func data(status: Int, headers: [(String, String)], contentLength: Int64) -> Data {
        var text = "HTTP/1.1 \(status) \(reason(status))\r\n"
        for (name, value) in headers {
            // A value is never allowed to start a header of its own. By
            // scalar: "\r\n" is one Character, which a Character filter misses.
            let clean = String(String.UnicodeScalarView(value.unicodeScalars.filter { $0 != "\r" && $0 != "\n" }))
            text += "\(name): \(clean)\r\n"
        }
        text += "Content-Length: \(contentLength)\r\nConnection: close\r\n\r\n"
        return Data(text.utf8)
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 408: "Request Timeout"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 421: "Misdirected Request"
        case 429: "Too Many Requests"
        case 431: "Request Header Fields Too Large"
        case 500: "Internal Server Error"
        case 501: "Not Implemented"
        case 503: "Service Unavailable"
        case 507: "Insufficient Storage"
        default: "Status"
        }
    }
}

/// A downloaded file's `Content-Disposition`: always an attachment, so the
/// browser saves it rather than showing it on the device's own address, with
/// a plain name (no quotes, no line breaks) and the exact one encoded.
public enum TransferNames {
    public static func attachment(_ name: String) -> String {
        let plain = String(name.unicodeScalars.map { scalar -> Character in
            scalar.isASCII && scalar.value >= 0x20 && scalar.value != 0x7F && scalar != "\"" && scalar != "\\"
                ? Character(scalar) : "_"
        })
        // ASCII letters and digits only: `alphanumerics` would let "é" through.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let exact = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? plain
        return "attachment; filename=\"\(plain)\"; filename*=UTF-8''\(exact)"
    }
}
