import CryptoKit
import Foundation
import Security

/// Digitally signed PDFs made here, byte by byte, as a signing app writes
/// them: a key made on the spot, a certificate for it (self-signed, or
/// issued by a made-up authority a test can trust), a detached CMS signature
/// over the file's bytes, and the file itself with its signature field and
/// byte range. Nothing is stored in a keychain and nothing is real.
public enum SyntheticSignatures {
    public enum KeyKind: Sendable { case p256, rsa2048 }
    public enum Digest: Sendable { case sha256, sha384 }

    /// What to do to the file, to see a check catch it.
    public enum Tamper: Sendable {
        case none
        /// A byte of the signed part changed after signing.
        case changeAByte
        /// A later revision saved after signing: allowed, but said so.
        case appendRevision
        /// The byte range's gap is wider than the signature.
        case gapNotExact
        /// The byte range does not start at the file's start.
        case notFromStart
        /// The container leaves the signer's certificate out.
        case leaveOutCertificate
        /// The signature made for other bytes.
        case wrongDigest
        /// The digest right, the signature over it damaged.
        case badSignature
        /// A second signature added in a later revision.
        case secondSignature
    }

    public struct Signed: Sendable {
        public let data: Data
        /// The authority that issued the signer's certificate, in DER, when
        /// `issued`: what a test trusts to see a signature confirmed.
        public let authority: Data?
    }

    /// A one-page PDF reading "Contract", signed by "Ana Lopez".
    public static func signedPDF(key kind: KeyKind = .p256, digest: Digest = .sha256, issued: Bool = false,
                                 tamper: Tamper = .none, subFilter: String = "adbe.pkcs7.detached") throws -> Signed {
        let signer = try Key(kind)
        let authority = issued ? try Key(.p256) : nil
        let authorityName = DERWriter.name("PaperTack Test Authority")
        let authorityCert = try authority.map { try certificate(subject: authorityName, key: $0, issuer: authorityName,
                                                                   issuerKey: $0, serial: 1, isAuthority: true) }
        let signerName = DERWriter.name("Ana Lopez")
        let signerCert = try certificate(subject: signerName, key: signer, issuer: authority == nil ? signerName : authorityName,
                                         issuerKey: authority ?? signer, serial: 4242, isAuthority: false)

        var pdf = PDFWriter()
        let placeholderLength = 8192
        let first = pdf.revisionWithSignature(subFilter: subFilter, placeholder: placeholderLength, tamperRange: tamper)
        func sign(_ bytes: [UInt8], range: [Int]) throws -> [UInt8] {
            var signed = Data(bytes[range[0]..<(range[0] + range[1])])
            signed.append(contentsOf: bytes[range[2]..<(range[2] + range[3])])
            let digestBytes: [UInt8] = tamper == .wrongDigest ? hash(Data("other bytes".utf8), digest) : hash(signed, digest)
            return try container(digest: digestBytes, digestKind: digest, signer: signer, signerCert: signerCert,
                                 issuerName: authority == nil ? signerName : authorityName, serial: 4242,
                                 certificates: tamper == .leaveOutCertificate ? [] : [signerCert] + (authorityCert.map { [$0] } ?? []),
                                 damageSignature: tamper == .badSignature)
        }
        var bytes = first.bytes
        let firstContainer = try sign(bytes, range: first.range)
        PDFWriter.fill(&bytes, contentsAt: first.contentsStart, length: placeholderLength, with: firstContainer)

        switch tamper {
        case .changeAByte:
            let marker = Array("Contract".utf8)
            if let at = bytes.firstRange(of: marker)?.lowerBound { bytes[at + 4] = UInt8(ascii: "e") }
        case .appendRevision:
            bytes += PDFWriter.appendedRevision(after: bytes, previousXref: first.xref)
        case .secondSignature:
            let second = PDFWriter.secondSignature(after: bytes, previousXref: first.xref, placeholder: placeholderLength)
            var all = second.bytes
            let secondContainer = try sign(all, range: second.range)
            PDFWriter.fill(&all, contentsAt: second.contentsStart, length: placeholderLength, with: secondContainer)
            bytes = all
        default:
            break
        }
        return Signed(data: Data(bytes), authority: authorityCert.map { Data($0) })
    }

    static func hash(_ data: Data, _ digest: Digest) -> [UInt8] {
        switch digest {
        case .sha256: Array(SHA256.hash(data: data))
        case .sha384: Array(SHA384.hash(data: data))
        }
    }

    // MARK: Keys and certificates

    struct Key {
        let kind: KeyKind
        let key: SecKey

        init(_ kind: KeyKind) throws {
            self.kind = kind
            let attributes: [CFString: Any] = kind == .p256
                ? [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256]
                : [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
            var error: Unmanaged<CFError>?
            guard let made = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else { throw SigningError.key }
            key = made
        }

        /// The algorithm identifier a signature by this key with `digest` names.
        func signatureAlgorithm(_ digest: Digest = .sha256) -> [UInt8] {
            switch (kind, digest) {
            case (.p256, .sha256): DERWriter.sequence([DERWriter.oid("1.2.840.10045.4.3.2")])
            case (.p256, .sha384): DERWriter.sequence([DERWriter.oid("1.2.840.10045.4.3.3")])
            case (.rsa2048, .sha256): DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.1.11"), DERWriter.null])
            case (.rsa2048, .sha384): DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.1.12"), DERWriter.null])
            }
        }

        func sign(_ message: [UInt8], digest: Digest = .sha256) throws -> [UInt8] {
            let algorithm: SecKeyAlgorithm
            switch (kind, digest) {
            case (.p256, .sha256): algorithm = .ecdsaSignatureMessageX962SHA256
            case (.p256, .sha384): algorithm = .ecdsaSignatureMessageX962SHA384
            case (.rsa2048, .sha256): algorithm = .rsaSignatureMessagePKCS1v15SHA256
            case (.rsa2048, .sha384): algorithm = .rsaSignatureMessagePKCS1v15SHA384
            }
            var error: Unmanaged<CFError>?
            guard let signature = SecKeyCreateSignature(key, algorithm, Data(message) as CFData, &error) as Data? else {
                throw SigningError.sign
            }
            return [UInt8](signature)
        }

        func publicKeyInfo() throws -> [UInt8] {
            guard let publicKey = SecKeyCopyPublicKey(key),
                  let raw = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else { throw SigningError.key }
            let algorithm = kind == .p256
                ? DERWriter.sequence([DERWriter.oid("1.2.840.10045.2.1"), DERWriter.oid("1.2.840.10045.3.1.7")])
                : DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.1.1"), DERWriter.null])
            return DERWriter.sequence([algorithm, DERWriter.bitString([UInt8](raw))])
        }
    }

    enum SigningError: Error { case key, sign }

    static func certificate(subject: [UInt8], key: Key, issuer: [UInt8], issuerKey: Key, serial: Int,
                            isAuthority: Bool) throws -> [UInt8] {
        let now = Date()
        var extensions: [[UInt8]] = [
            // Subject key identifier: a hash of the key.
            DERWriter.sequence([DERWriter.oid("2.5.29.14"),
                                DERWriter.octetString(DERWriter.octetString(Array(Insecure.SHA1.hash(data: Data(try key.publicKeyInfo())))))]),
        ]
        if isAuthority {
            extensions.append(DERWriter.sequence([DERWriter.oid("2.5.29.19"), DERWriter.boolean(true),
                                                  DERWriter.octetString(DERWriter.sequence([DERWriter.boolean(true)]))]))
            extensions.append(DERWriter.sequence([DERWriter.oid("2.5.29.15"), DERWriter.boolean(true),
                                                  DERWriter.octetString(DERWriter.bitString([0x06], unused: 1))]))
        }
        let tbs = DERWriter.sequence([
            DERWriter.context(0, constructed: true, DERWriter.integer(2)),
            DERWriter.integer(serial),
            issuerKey.signatureAlgorithm(),
            issuer,
            DERWriter.sequence([DERWriter.utcTime(now.addingTimeInterval(-86_400)), DERWriter.utcTime(now.addingTimeInterval(86_400 * 365))]),
            subject,
            try key.publicKeyInfo(),
            DERWriter.context(3, constructed: true, DERWriter.sequence(extensions)),
        ])
        return DERWriter.sequence([tbs, issuerKey.signatureAlgorithm(), DERWriter.bitString(try issuerKey.sign(tbs))])
    }

    /// A detached CMS SignedData over a document whose digest is `digest`.
    static func container(digest: [UInt8], digestKind: Digest, signer: Key, signerCert: [UInt8], issuerName: [UInt8],
                          serial: Int, certificates: [[UInt8]], damageSignature: Bool = false) throws -> [UInt8] {
        let digestAlgorithm = DERWriter.sequence([DERWriter.oid(digestKind == .sha256 ? "2.16.840.1.101.3.4.2.1" : "2.16.840.1.101.3.4.2.2"),
                                                  DERWriter.null])
        let attributes = [
            DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.9.3"), DERWriter.set([DERWriter.oid("1.2.840.113549.1.7.1")])]),
            DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.9.5"), DERWriter.set([DERWriter.utcTime(Date(timeIntervalSince1970: 1_795_000_000))])]),
            DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.9.4"), DERWriter.set([DERWriter.octetString(digest)])]),
        ].flatMap { $0 }
        var signature = try signer.sign(DERWriter.tlv(0x31, attributes), digest: digestKind)
        if damageSignature { signature[signature.count - 1] ^= 0x01 }
        let signerInfo = DERWriter.sequence([
            DERWriter.integer(1),
            DERWriter.sequence([issuerName, DERWriter.integer(serial)]),
            digestAlgorithm,
            DERWriter.tlv(0xA0, attributes),
            signer.signatureAlgorithm(digestKind),
            DERWriter.octetString(signature),
        ])
        var signedData: [[UInt8]] = [DERWriter.integer(1), DERWriter.set([digestAlgorithm]),
                                     DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.7.1")])]
        if !certificates.isEmpty { signedData.append(DERWriter.tlv(0xA0, certificates.flatMap { $0 })) }
        signedData.append(DERWriter.set([signerInfo]))
        return DERWriter.sequence([DERWriter.oid("1.2.840.113549.1.7.2"),
                                   DERWriter.context(0, constructed: true, DERWriter.sequence(signedData))])
    }
}

/// Just enough DER writing for certificates and CMS.
enum DERWriter {
    static func length(_ count: Int) -> [UInt8] {
        if count < 0x80 { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var value = count
        while value > 0 { bytes.insert(UInt8(value & 0xFF), at: 0); value >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }
    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }
    static func sequence(_ items: [[UInt8]]) -> [UInt8] { tlv(0x30, items.flatMap { $0 }) }
    static func set(_ items: [[UInt8]]) -> [UInt8] { tlv(0x31, items.flatMap { $0 }) }
    static func context(_ number: UInt8, constructed: Bool, _ content: [UInt8]) -> [UInt8] {
        tlv((constructed ? 0xA0 : 0x80) | number, content)
    }
    static let null: [UInt8] = [0x05, 0x00]
    static func boolean(_ value: Bool) -> [UInt8] { [0x01, 0x01, value ? 0xFF : 0x00] }
    static func integer(_ value: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = value
        repeat { bytes.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 } while rest > 0
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(0x02, bytes)
    }
    static func octetString(_ bytes: [UInt8]) -> [UInt8] { tlv(0x04, bytes) }
    static func bitString(_ bytes: [UInt8], unused: UInt8 = 0) -> [UInt8] { tlv(0x03, [unused] + bytes) }
    static func utf8(_ text: String) -> [UInt8] { tlv(0x0C, Array(text.utf8)) }
    static func utcTime(_ date: Date) -> [UInt8] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(0x17, Array(formatter.string(from: date).utf8))
    }
    static func oid(_ dotted: String) -> [UInt8] {
        let parts = dotted.split(separator: ".").compactMap { UInt64($0) }
        var bytes: [UInt8] = [UInt8(parts[0] * 40 + parts[1])]
        for var part in parts.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(part & 0x7F)]
            part >>= 7
            while part > 0 { chunk.insert(UInt8(part & 0x7F) | 0x80, at: 0); part >>= 7 }
            bytes += chunk
        }
        return tlv(0x06, bytes)
    }
    static func name(_ commonName: String) -> [UInt8] {
        sequence([set([sequence([oid("2.5.4.3"), utf8(commonName)])])])
    }
}

/// The PDF itself: one page, a form with one signature field, and later
/// revisions appended after signing.
struct PDFWriter {
    struct Revision {
        var bytes: [UInt8]
        var range: [Int]
        var contentsStart: Int
        var xref: Int
    }

    static func zeros(_ count: Int) -> String { String(repeating: "0", count: count * 2) }

    /// The first revision, its byte range written in, ready for its signature.
    mutating func revisionWithSignature(subFilter: String, placeholder: Int, tamperRange tamper: SyntheticSignatures.Tamper) -> Revision {
        let text = "BT /F1 18 Tf 72 700 Td (Contract) Tj ET"
        let objects: [String] = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm 5 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 8 0 R >> >> /Contents 6 0 R /Annots [4 0 R] >>",
            "<< /FT /Sig /T (Signature1) /Type /Annot /Subtype /Widget /Rect [0 0 0 0] /F 132 /P 3 0 R /V 7 0 R >>",
            "<< /Fields [4 0 R] /SigFlags 3 >>",
            "<< /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream",
            "<< /Type /Sig /Filter /Adobe.PPKLite /SubFilter /\(subFilter) /Name (Ana Lopez) /M (D:20261120093000Z) /Reason (Approved) /Location (Lyon) /ByteRange [0000000000 0000000000 0000000000 0000000000] /Contents <\(Self.zeros(placeholder))> >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        ]
        var out = Array("%PDF-1.7\n".utf8)
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(out.count)
            out += Array("\(index + 1) 0 obj\n\(body)\nendobj\n".utf8)
        }
        let xref = out.count
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { table += String(format: "%010d 00000 n \n", offset) }
        table += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        out += Array(table.utf8)
        let start = out.firstRange(of: Array("/Contents <".utf8))!.upperBound - 1
        let end = start + placeholder * 2 + 2
        var range = [0, start, end, out.count - end]
        switch tamper {
        case .gapNotExact: range = [0, start, end + 5, out.count - end - 5]
        case .notFromStart: range = [10, start - 10, end, out.count - end]
        default: break
        }
        Self.write(range, into: &out, at: out.firstRange(of: Array("/ByteRange [".utf8))!.upperBound)
        return Revision(bytes: out, range: range, contentsStart: start, xref: xref)
    }

    static func write(_ range: [Int], into bytes: inout [UInt8], at offset: Int) {
        let text = range.map { String(format: "%010d", $0) }.joined(separator: " ")
        bytes.replaceSubrange(offset..<(offset + text.utf8.count), with: Array(text.utf8))
    }

    /// The signature's container as hex, padded with zeros, in the gap.
    static func fill(_ bytes: inout [UInt8], contentsAt start: Int, length: Int, with container: [UInt8]) {
        let hex = Array(container.map { String(format: "%02X", $0) }.joined().utf8)
        precondition(hex.count <= length * 2)
        bytes.replaceSubrange((start + 1)..<(start + 1 + hex.count), with: hex)
    }

    /// A later revision adding one object, as an app saving a small change does.
    static func appendedRevision(after bytes: [UInt8], previousXref: Int) -> [UInt8] {
        var out: [UInt8] = []
        let offset = bytes.count
        out += Array("9 0 obj\n<< /Producer (Later edit) >>\nendobj\n".utf8)
        let xref = bytes.count + out.count
        out += Array("xref\n9 1\n\(String(format: "%010d", offset)) 00000 n \ntrailer\n<< /Size 10 /Root 1 0 R /Prev \(previousXref) >>\nstartxref\n\(xref)\n%%EOF\n".utf8)
        return out
    }

    /// A later revision adding a second signature field, signed over the
    /// whole file as it then is.
    static func secondSignature(after bytes: [UInt8], previousXref: Int, placeholder: Int) -> Revision {
        var out = bytes
        let form = out.count
        out += Array("5 0 obj\n<< /Fields [4 0 R 9 0 R] /SigFlags 3 >>\nendobj\n".utf8)
        let field = out.count
        out += Array("9 0 obj\n<< /FT /Sig /T (Signature2) /Type /Annot /Subtype /Widget /Rect [0 0 0 0] /F 132 /P 3 0 R /V 10 0 R >>\nendobj\n".utf8)
        let value = out.count
        out += Array("10 0 obj\n<< /Type /Sig /Filter /Adobe.PPKLite /SubFilter /adbe.pkcs7.detached /Name (Ana Lopez) /M (D:20261121093000Z) /ByteRange [0000000000 0000000000 0000000000 0000000000] /Contents <\(zeros(placeholder))> >>\nendobj\n".utf8)
        let xref = out.count
        out += Array(("xref\n5 1\n\(String(format: "%010d", form)) 00000 n \n9 2\n\(String(format: "%010d", field)) 00000 n \n\(String(format: "%010d", value)) 00000 n \n"
                      + "trailer\n<< /Size 11 /Root 1 0 R /Prev \(previousXref) >>\nstartxref\n\(xref)\n%%EOF\n").utf8)
        let search = out[value...]
        let start = search.firstRange(of: Array("/Contents <".utf8))!.upperBound - 1
        let end = start + placeholder * 2 + 2
        let range = [0, start, end, out.count - end]
        write(range, into: &out, at: search.firstRange(of: Array("/ByteRange [".utf8))!.upperBound)
        return Revision(bytes: out, range: range, contentsStart: start, xref: xref)
    }
}
