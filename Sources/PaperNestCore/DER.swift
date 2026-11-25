import Foundation

/// A reader for DER, the encoding of certificates and of the signatures PDFs
/// carry (`CMSSignature`). Everything it reads is untrusted: every length is
/// checked against what is there, and anything it does not expect —
/// indefinite lengths (BER), multi-byte tags, lengths beyond 32 bits — is
/// refused rather than guessed at. It never crashes on bad input; it throws.
public struct DER: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case malformed
        case unsupported
    }

    /// One element: its tag, and where its content and the whole of it lie
    /// in the bytes it was read from.
    public struct Node: Hashable, Sendable {
        public let tag: UInt8
        /// The whole element, header included.
        public let range: Range<Int>
        /// The content, after the header.
        public let content: Range<Int>

        public var isConstructed: Bool { tag & 0x20 != 0 }
    }

    public let bytes: [UInt8]

    public init(_ bytes: [UInt8]) { self.bytes = bytes }
    public init(_ data: Data) { bytes = [UInt8](data) }

    // Universal tags used here.
    public static let integer: UInt8 = 0x02
    public static let bitString: UInt8 = 0x03
    public static let octetString: UInt8 = 0x04
    public static let objectIdentifier: UInt8 = 0x06
    public static let utcTime: UInt8 = 0x17
    public static let generalizedTime: UInt8 = 0x18
    public static let sequence: UInt8 = 0x30
    public static let set: UInt8 = 0x31

    /// The element starting at `offset`, which must end by `end`.
    public func node(at offset: Int, end: Int? = nil) throws -> Node {
        let limit = min(end ?? bytes.count, bytes.count)
        guard offset >= 0, offset + 2 <= limit else { throw Failure.malformed }
        let tag = bytes[offset]
        // High tag numbers (0x1F) are not used by what this reads.
        guard tag & 0x1F != 0x1F else { throw Failure.unsupported }
        let first = bytes[offset + 1]
        var length = 0
        var headerLength = 2
        if first < 0x80 {
            length = Int(first)
        } else if first == 0x80 {
            // Indefinite length: BER, not DER.
            throw Failure.unsupported
        } else {
            let count = Int(first & 0x7F)
            guard count <= 4, offset + 2 + count <= limit else { throw Failure.malformed }
            for index in 0..<count { length = length << 8 | Int(bytes[offset + 2 + index]) }
            headerLength += count
        }
        let start = offset + headerLength
        guard length >= 0, start + length <= limit else { throw Failure.malformed }
        return Node(tag: tag, range: offset..<(start + length), content: start..<(start + length))
    }

    /// The first element of the bytes. What follows it is not looked at: a
    /// PDF pads its signature with zeros after the element.
    public func root() throws -> Node { try node(at: 0) }

    /// The elements inside a constructed one, in order.
    public func children(of parent: Node) throws -> [Node] {
        guard parent.isConstructed else { throw Failure.malformed }
        var found: [Node] = []
        var offset = parent.content.lowerBound
        while offset < parent.content.upperBound {
            let child = try node(at: offset, end: parent.content.upperBound)
            found.append(child)
            offset = child.range.upperBound
            guard found.count <= 10_000 else { throw Failure.malformed }
        }
        return found
    }

    /// The children of `parent`, which must carry `tag`.
    public func children(of parent: Node, expecting tag: UInt8) throws -> [Node] {
        guard parent.tag == tag else { throw Failure.malformed }
        return try children(of: parent)
    }

    public func content(_ node: Node) -> ArraySlice<UInt8> { bytes[node.content] }
    public func whole(_ node: Node) -> ArraySlice<UInt8> { bytes[node.range] }

    /// An object identifier's dotted form: "1.2.840.113549.1.7.2".
    public func objectIdentifier(_ node: Node) throws -> String {
        guard node.tag == Self.objectIdentifier, !node.content.isEmpty else { throw Failure.malformed }
        var parts: [UInt64] = []
        var value: UInt64 = 0
        var digits = 0
        for byte in bytes[node.content] {
            guard digits < 9 else { throw Failure.malformed }
            value = value << 7 | UInt64(byte & 0x7F)
            digits += 1
            if byte & 0x80 == 0 {
                parts.append(value)
                value = 0
                digits = 0
            }
        }
        guard digits == 0, let first = parts.first else { throw Failure.malformed }
        let head: [UInt64] = first < 40 ? [0, first] : first < 80 ? [1, first - 40] : [2, first - 80]
        return (head + parts.dropFirst()).map(String.init).joined(separator: ".")
    }

    /// A UTCTime or GeneralizedTime, in UTC.
    public func time(_ node: Node) throws -> Date {
        guard node.tag == Self.utcTime || node.tag == Self.generalizedTime,
              let text = String(bytes: bytes[node.content], encoding: .ascii) else { throw Failure.malformed }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in node.tag == Self.utcTime ? ["yyMMddHHmmss'Z'", "yyMMddHHmm'Z'"]
                                                : ["yyyyMMddHHmmss'Z'", "yyyyMMddHHmmss.SSS'Z'"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        throw Failure.malformed
    }
}
