import Foundation

/// Who may use a Wi-Fi transfer: whoever types the code shown on the device.
///
/// The code is six digits from a cryptographic random source. A correct code
/// gives a session token (256 bits) that every other request must carry.
/// Wrong codes are counted per address: five from one address lock that
/// address out for thirty seconds, so one guesser on the network cannot keep
/// the person locked out. After twenty wrong codes in all, the code itself
/// changes. Codes and tokens are compared in constant time.
public struct TransferAccess {
    public enum Answer: Equatable, Sendable {
        case granted(token: String)
        /// Wrong; `left` more from this address before it is locked out.
        case wrong(left: Int)
        /// Too many wrong codes from this address: try again after `until`.
        case locked(until: Date)
    }

    public static let codeLength = 6
    public static let triesPerAddress = 5
    public static let lockout: TimeInterval = 30
    public static let wrongCodesBeforeNewCode = 20

    public private(set) var code: String
    /// Wrong codes since the code was last changed, from everyone.
    public private(set) var wrongCodes = 0
    private var failures: [String: (count: Int, lockedUntil: Date?)] = [:]
    private var tokens: Set<String> = []
    private var random: Generator

    /// A generator of any kind, as one concrete type the random APIs take.
    private struct Generator: RandomNumberGenerator {
        var base: any RandomNumberGenerator
        mutating func next() -> UInt64 { base.next() }
    }

    public init(random: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
        self.random = Generator(base: random)
        code = ""
        code = makeCode()
    }

    /// What typing `attempt` from `address` comes to, at `now`.
    public mutating func enter(_ attempt: String, from address: String, now: Date = Date()) -> Answer {
        var record = failures[address] ?? (0, nil)
        if let until = record.lockedUntil {
            if now < until { return .locked(until: until) }
            record = (0, nil)
        }
        if Self.equal(attempt.filter(\.isNumber), code) {
            failures[address] = nil
            let token = makeToken()
            tokens.insert(token)
            return .granted(token: token)
        }
        wrongCodes += 1
        record.count += 1
        if wrongCodes >= Self.wrongCodesBeforeNewCode {
            code = makeCode()
            wrongCodes = 0
        }
        if record.count >= Self.triesPerAddress {
            let until = now.addingTimeInterval(Self.lockout)
            failures[address] = (record.count, until)
            return .locked(until: until)
        }
        failures[address] = record
        return .wrong(left: Self.triesPerAddress - record.count)
    }

    /// Whether `token` was given for a correct code.
    public func isValid(_ token: String?) -> Bool {
        guard let token, !token.isEmpty else { return false }
        // Every token is looked at, so the time taken does not tell which.
        var found = false
        for known in tokens where Self.equal(token, known) { found = true }
        return found
    }

    /// Equal strings, in time that depends only on their lengths.
    public static func equal(_ a: String, _ b: String) -> Bool {
        let (x, y) = (Array(a.utf8), Array(b.utf8))
        guard x.count == y.count else { return false }
        var difference: UInt8 = 0
        for index in x.indices { difference |= x[index] ^ y[index] }
        return difference == 0
    }

    private mutating func makeCode() -> String {
        (0..<Self.codeLength).map { _ in String(Int.random(in: 0...9, using: &random)) }.joined()
    }

    private mutating func makeToken() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &random)) }.joined()
    }
}

/// Addresses a Wi-Fi transfer answers: this device's own (loopback), and the
/// local network's private and link-local ranges. Nothing from the internet.
public enum LocalNetwork {
    public static func isLocal(_ host: String) -> Bool {
        var text = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }   // fe80::1%en0
        if text.hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }                // IPv4 mapped
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let parts = pieces.compactMap { UInt8($0) }
        // Four numbers and nothing else: "192.168.1.20.example.com" is a name, not an address.
        if parts.count == 4, pieces.count == 4, !text.contains(":") {
            switch (parts[0], parts[1]) {
            case (127, _), (10, _), (192, 168), (169, 254): return true
            case (172, let second): return (16...31).contains(second)
            default: return false
            }
        }
        guard text.contains(":") else { return false }
        if text == "::1" { return true }
        let first = text.split(separator: ":").first.flatMap { UInt16($0, radix: 16) } ?? 0
        return (first & 0xFE00) == 0xFC00      // fc00::/7, unique local
            || (first & 0xFFC0) == 0xFE80      // fe80::/10, link local
    }
}
