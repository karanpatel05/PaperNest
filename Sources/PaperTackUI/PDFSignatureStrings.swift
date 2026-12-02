import Foundation

/// Digital signatures in PDFs. Their keys are the block marked "PDF
/// signatures" in the en/fr/es `Localizable.strings`; `LocalizationTests`
/// reads this file too.
extension L10n {
    static var signaturesTitle: String { tr("signatures.title") }
    static var signaturesEmpty: String { tr("signatures.empty") }
    static var signaturesEmptyDetail: String { tr("signatures.empty.detail") }
    static var signaturesMissing: String { tr("signatures.missing") }
    static var signaturesValid: String { tr("signatures.valid") }
    static var signaturesUnconfirmed: String { tr("signatures.unconfirmed") }
    static var signaturesInvalid: String { tr("signatures.invalid") }
    static var signaturesUncheckableFormat: String { tr("signatures.uncheckable.format") }
    static var signaturesUncheckableAlgorithm: String { tr("signatures.uncheckable.algorithm") }
    static var signaturesUncheckableCertificate: String { tr("signatures.uncheckable.certificate") }
    static var signaturesUncheckableMalformed: String { tr("signatures.uncheckable.malformed") }
    static var signaturesUncheckableTimestamp: String { tr("signatures.uncheckable.timestamp") }
    static var signaturesChangedAfter: String { tr("signatures.changedAfter") }
    static func signaturesSignedAt(_ date: String) -> String { tr("signatures.signedAt", date) }
    static func signaturesReason(_ reason: String) -> String { tr("signatures.reason", reason) }
    static func signaturesLocation(_ place: String) -> String { tr("signatures.location", place) }
    static func signaturesFrom(_ file: String) -> String { tr("signatures.from", file) }
    static var signaturesUnknownSigner: String { tr("signatures.unknownSigner") }
    static var signaturesNote: String { tr("signatures.note") }
}
