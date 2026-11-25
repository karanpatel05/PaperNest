import Foundation

/// A digital signature in one of a document's original PDFs, as checked: who
/// signed, when their clock said, and whether the signed file is intact and
/// its signer known. Read from the original each time; nothing is stored.
public struct PDFSignature: Identifiable, Hashable, Sendable {
    /// What checking found. Nothing is valid unless every step held.
    public enum Status: Hashable, Sendable {
        /// The signed bytes are as signed, and a root this device trusts
        /// vouches for the signer's certificate.
        case valid
        /// The signed bytes are as signed, but no root this device trusts
        /// vouches for the signer: who they are is their word alone. Most
        /// PDF signatures read so on Apple devices, whose roots are not
        /// Adobe's list.
        case unconfirmed
        /// The signed bytes are not what was signed, or the signature does
        /// not match its certificate.
        case invalid
        /// A kind of signature, algorithm or encoding not checked here.
        case uncheckable(Reason)
    }

    public enum Reason: String, Hashable, Sendable {
        case unsupportedFormat
        case unsupportedAlgorithm
        case missingCertificate
        case malformed
        /// A timestamp of the whole document rather than a person's signature.
        case timestamp
    }

    /// Stable for one document: the original and the field.
    public var id: String
    public var asset: AssetID
    /// The original's own name, for a document made of several files.
    public var source: String?
    /// The form field the signature fills ("Signature1").
    public var field: String?
    public var status: Status
    /// Who signed: the name in their certificate when the signature verified
    /// with its key; otherwise what the signature itself says (`/Name`).
    public var signer: String?
    /// When the signer's own clock said it was signed: its word, not a fact.
    public var signedAt: Date?
    public var reason: String?
    public var location: String?
    /// The file has more after the part this signature covers: changes
    /// saved after signing, such as a later signature or filled fields.
    public var changedAfter: Bool

    public init(id: String, asset: AssetID, source: String? = nil, field: String? = nil, status: Status,
                signer: String? = nil, signedAt: Date? = nil, reason: String? = nil, location: String? = nil,
                changedAfter: Bool = false) {
        self.id = id
        self.asset = asset
        self.source = source
        self.field = field
        self.status = status
        self.signer = signer
        self.signedAt = signedAt
        self.reason = reason
        self.location = location
        self.changedAfter = changedAfter
    }
}
