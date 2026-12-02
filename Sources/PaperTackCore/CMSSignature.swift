import CryptoKit
import Foundation
import Security

/// Checks a detached CMS signature — the PKCS #7 container a signed PDF keeps
/// in its signature's `/Contents` — over the bytes it signs.
///
/// iOS has no CMS decoder, so the container is read here (`DER`) and the
/// signature checked with the system's own primitives: the signer's
/// certificate (`SecCertificate`), its key (`SecKeyVerifySignature`) and the
/// system's trust in it (`SecTrust`). Nothing is called valid unless every
/// step holds; anything not handled here is "can't be checked", never valid.
public enum CMSSignature {
    public struct Result: Equatable, Sendable {
        public var status: PDFSignature.Status
        /// Who signed, as their certificate names them (only when it is the
        /// certificate whose key the signature verified with).
        public var signer: String?
        /// When the signer's own clock said it was signed.
        public var signingTime: Date?
    }

    // Object identifiers.
    static let signedData = "1.2.840.113549.1.7.2"
    static let data = "1.2.840.113549.1.7.1"
    static let contentTypeAttribute = "1.2.840.113549.1.9.3"
    static let messageDigestAttribute = "1.2.840.113549.1.9.4"
    static let signingTimeAttribute = "1.2.840.113549.1.9.5"
    static let subjectKeyIdentifier = "2.5.29.14"

    enum Digest: Sendable {
        case sha256, sha384, sha512
        func hash(_ data: Data) -> [UInt8] {
            switch self {
            case .sha256: Array(SHA256.hash(data: data))
            case .sha384: Array(SHA384.hash(data: data))
            case .sha512: Array(SHA512.hash(data: data))
            }
        }
        init?(oid: String) {
            switch oid {
            case "2.16.840.1.101.3.4.2.1": self = .sha256
            case "2.16.840.1.101.3.4.2.2": self = .sha384
            case "2.16.840.1.101.3.4.2.3": self = .sha512
            default: return nil
            }
        }
    }

    /// The key algorithm for a signature algorithm, with the digest the
    /// signer named for the rest.
    static func algorithm(_ oid: String, digest: Digest) -> SecKeyAlgorithm? {
        func rsa(_ digest: Digest) -> SecKeyAlgorithm {
            switch digest {
            case .sha256: .rsaSignatureMessagePKCS1v15SHA256
            case .sha384: .rsaSignatureMessagePKCS1v15SHA384
            case .sha512: .rsaSignatureMessagePKCS1v15SHA512
            }
        }
        func ecdsa(_ digest: Digest) -> SecKeyAlgorithm {
            switch digest {
            case .sha256: .ecdsaSignatureMessageX962SHA256
            case .sha384: .ecdsaSignatureMessageX962SHA384
            case .sha512: .ecdsaSignatureMessageX962SHA512
            }
        }
        switch oid {
        case "1.2.840.113549.1.1.1": return rsa(digest)               // rsaEncryption
        case "1.2.840.113549.1.1.11": return rsa(.sha256)
        case "1.2.840.113549.1.1.12": return rsa(.sha384)
        case "1.2.840.113549.1.1.13": return rsa(.sha512)
        case "1.2.840.10045.2.1": return ecdsa(digest)                 // id-ecPublicKey
        case "1.2.840.10045.4.3.2": return ecdsa(.sha256)
        case "1.2.840.10045.4.3.3": return ecdsa(.sha384)
        case "1.2.840.10045.4.3.4": return ecdsa(.sha512)
        default: return nil                                            // RSA-PSS, SHA-1 and the rest
        }
    }

    /// Checks `container` over `signed`. `anchors` replaces the system's
    /// trusted roots, for tests; the app leaves it nil.
    public static func check(_ container: [UInt8], over signed: Data, anchors: [SecCertificate]? = nil) -> Result {
        do {
            return try checking(container, over: signed, anchors: anchors)
        } catch let failure as Uncheckable {
            return Result(status: .uncheckable(failure.reason), signer: nil, signingTime: nil)
        } catch {
            return Result(status: .uncheckable(.malformed), signer: nil, signingTime: nil)
        }
    }

    struct Uncheckable: Error { let reason: PDFSignature.Reason }

    private static func checking(_ container: [UInt8], over signed: Data, anchors: [SecCertificate]?) throws -> Result {
        let der = DER(container)
        let contentInfo = try der.children(of: try der.root(), expecting: DER.sequence)
        guard contentInfo.count == 2, try der.objectIdentifier(contentInfo[0]) == signedData,
              contentInfo[1].tag == 0xA0, let explicit = try der.children(of: contentInfo[1]).first
        else { throw Uncheckable(reason: .unsupportedFormat) }
        let signedDataFields = try der.children(of: explicit, expecting: DER.sequence)
        guard signedDataFields.count >= 4 else { throw Uncheckable(reason: .malformed) }

        // Detached: the content is the PDF's bytes, not in the container.
        let encapsulated = try der.children(of: signedDataFields[2], expecting: DER.sequence)
        guard let contentType = encapsulated.first, try der.objectIdentifier(contentType) == data, encapsulated.count == 1
        else { throw Uncheckable(reason: .unsupportedFormat) }

        var certificates: [[UInt8]] = []
        var signerInfos: [DER.Node] = []
        for field in signedDataFields.dropFirst(3) {
            switch field.tag {
            case 0xA0: certificates = try der.children(of: field).filter { $0.tag == DER.sequence }.map { Array(der.whole($0)) }
            case 0xA1: continue
            case DER.set: signerInfos = try der.children(of: field)
            default: throw Uncheckable(reason: .malformed)
            }
        }
        // One signer: a PDF signature is one person's.
        guard signerInfos.count == 1 else { throw Uncheckable(reason: .unsupportedFormat) }
        let info = try der.children(of: signerInfos[0], expecting: DER.sequence)
        guard info.count >= 5 else { throw Uncheckable(reason: .malformed) }

        let identifier = info[1]
        let digestAlgorithm = try der.children(of: info[2], expecting: DER.sequence)
        guard let digestOID = try digestAlgorithm.first.map(der.objectIdentifier), let digest = Digest(oid: digestOID)
        else { throw Uncheckable(reason: .unsupportedAlgorithm) }

        var index = 3
        var signedAttributes: DER.Node?
        if info[index].tag == 0xA0 {
            signedAttributes = info[index]
            index += 1
        }
        // The signature's algorithm, then the signature.
        guard index + 1 < info.count else { throw Uncheckable(reason: .malformed) }
        let signatureAlgorithm = try der.children(of: info[index], expecting: DER.sequence)
        guard let algorithmOID = try signatureAlgorithm.first.map(der.objectIdentifier),
              let keyAlgorithm = algorithm(algorithmOID, digest: digest)
        else { throw Uncheckable(reason: .unsupportedAlgorithm) }
        guard info[index + 1].tag == DER.octetString else { throw Uncheckable(reason: .malformed) }
        let signature = Data(der.content(info[index + 1]))

        // What the signature is over: the signed attributes, as they are in
        // the container with their tag made a SET's, or the bytes themselves.
        var message = signed
        var signingTime: Date?
        if let attributes = signedAttributes {
            var digests: [[UInt8]] = []
            var contentTypes: [String] = []
            for attribute in try der.children(of: attributes) {
                let parts = try der.children(of: attribute, expecting: DER.sequence)
                guard parts.count == 2 else { throw Uncheckable(reason: .malformed) }
                let values = try der.children(of: parts[1], expecting: DER.set)
                switch try der.objectIdentifier(parts[0]) {
                case messageDigestAttribute:
                    guard values.count == 1, values[0].tag == DER.octetString else { throw Uncheckable(reason: .malformed) }
                    digests.append(Array(der.content(values[0])))
                case contentTypeAttribute:
                    guard values.count == 1 else { throw Uncheckable(reason: .malformed) }
                    contentTypes.append(try der.objectIdentifier(values[0]))
                case signingTimeAttribute:
                    if let value = values.first { signingTime = try? der.time(value) }
                default:
                    continue
                }
            }
            guard digests.count == 1, contentTypes == [data] else { throw Uncheckable(reason: .malformed) }
            // The bytes signed are not the bytes the signature was made for.
            guard digests[0] == digest.hash(signed) else {
                return Result(status: .invalid, signer: nil, signingTime: signingTime)
            }
            var raw = Array(der.whole(attributes))
            raw[0] = DER.set
            message = Data(raw)
        }

        // The signer's certificate, by what the signature names it by.
        let candidates = try certificates.filter { try matches(identifier, in: der, certificate: $0) }
        guard let signerBytes = candidates.first,
              let certificate = SecCertificateCreateWithData(nil, Data(signerBytes) as CFData),
              let key = SecCertificateCopyKey(certificate)
        else { throw Uncheckable(reason: .missingCertificate) }
        guard SecKeyIsAlgorithmSupported(key, .verify, keyAlgorithm) else { throw Uncheckable(reason: .unsupportedAlgorithm) }
        var error: Unmanaged<CFError>?
        guard SecKeyVerifySignature(key, keyAlgorithm, message as CFData, signature as CFData, &error) else {
            return Result(status: .invalid, signer: nil, signingTime: signingTime)
        }
        let name = SecCertificateCopySubjectSummary(certificate) as String?

        // Intact. Whether the signer is who the certificate says depends on
        // whether a root this device trusts vouches for it.
        let others = certificates.filter { $0 != signerBytes }.compactMap { SecCertificateCreateWithData(nil, Data($0) as CFData) }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(([certificate] + others) as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess,
              let trust else {
            return Result(status: .unconfirmed, signer: name, signingTime: signingTime)
        }
        if let anchors {
            SecTrustSetAnchorCertificates(trust, anchors as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
        }
        let trusted = SecTrustEvaluateWithError(trust, nil)
        return Result(status: trusted ? .valid : .unconfirmed, signer: name, signingTime: signingTime)
    }

    /// Whether `certificate` is the one a SignerInfo's identifier names: by
    /// issuer and serial number (version 1), or by subject key identifier.
    static func matches(_ identifier: DER.Node, in der: DER, certificate: [UInt8]) throws -> Bool {
        let cert = DER(certificate)
        let parts = try cert.children(of: try cert.root(), expecting: DER.sequence)
        guard let tbsNode = parts.first else { return false }
        var tbs = try cert.children(of: tbsNode, expecting: DER.sequence)
        if tbs.first?.tag == 0xA0 { tbs.removeFirst() }   // version
        guard tbs.count >= 6 else { return false }
        let serial = cert.whole(tbs[0]), issuer = cert.whole(tbs[2])
        switch identifier.tag {
        case DER.sequence:
            let named = try der.children(of: identifier)
            guard named.count == 2 else { return false }
            return Array(der.whole(named[0])) == Array(issuer) && Array(der.whole(named[1])) == Array(serial)
        case 0x80:
            let wanted = Array(der.content(identifier))
            guard let extensions = tbs.first(where: { $0.tag == 0xA3 }),
                  let list = try cert.children(of: extensions).first else { return false }
            for item in try cert.children(of: list, expecting: DER.sequence) {
                let fields = try cert.children(of: item, expecting: DER.sequence)
                guard let id = fields.first, try cert.objectIdentifier(id) == subjectKeyIdentifier,
                      let value = fields.last, value.tag == DER.octetString else { continue }
                let inner = DER(Array(cert.content(value)))
                let keyID = try inner.root()
                return keyID.tag == DER.octetString && Array(inner.content(keyID)) == wanted
            }
            return false
        default:
            return false
        }
    }
}
