import Foundation

/// Today's date and a printed name placed with a signature. The keys are the
/// block marked "Signature captions" in the en/fr/es `Localizable.strings`.
extension L10n {
    static var signatureCaptionDate: String { tr("signature.caption.date") }
    static var signatureCaptionName: String { tr("signature.caption.name") }
    static var signatureCaptionNameField: String { tr("signature.caption.nameField") }
    /// Why the switches are off on a turned page.
    static var signatureCaptionTurned: String { tr("signature.caption.turned") }
}
