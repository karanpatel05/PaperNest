import Foundation

/// What readers of an exported PDF may do, as the person exporting chooses.
/// The keys are the block marked "Reader limits" in the en/fr/es
/// `Localizable.strings`.
extension L10n {
    static var readerLimitsTitle: String { tr("export.limits.title") }
    static var readerLimitsPrinting: String { tr("export.limits.printing") }
    static var readerLimitsCopying: String { tr("export.limits.copying") }
    /// Under the switches: what the limits are worth, said plainly.
    static var readerLimitsFooter: String { tr("export.limits.footer") }
    /// Added when the document's author already switched something off.
    static var readerLimitsAuthor: String { tr("export.limits.author") }
    static var readerLimitsNotSupported: String { tr("export.limits.notSupported") }
}
