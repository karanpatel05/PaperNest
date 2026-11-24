import Foundation

/// Page numbers and headers in the export sheet. Their keys are the block
/// marked "Page marks" in the en/fr/es `Localizable.strings`;
/// `LocalizationTests` reads this file too.
extension L10n {
    static var pageMarksTitle: String { tr("pagemarks.title") }
    static var pageMarksNumbers: String { tr("pagemarks.numbers") }
    static var pageMarksNone: String { tr("pagemarks.none") }
    static var pageMarksPlain: String { tr("pagemarks.plain") }
    static var pageMarksOfTotal: String { tr("pagemarks.ofTotal") }
    static var pageMarksBates: String { tr("pagemarks.bates") }
    static var pageMarksPosition: String { tr("pagemarks.position") }
    static var pageMarksBottomCenter: String { tr("pagemarks.bottomCenter") }
    static var pageMarksBottomRight: String { tr("pagemarks.bottomRight") }
    static var pageMarksTopRight: String { tr("pagemarks.topRight") }
    static func pageMarksStartAt(_ number: Int) -> String { tr("pagemarks.startAt", number) }
    static var pageMarksPrefix: String { tr("pagemarks.prefix") }
    static func pageMarksDigits(_ count: Int) -> String { tr("pagemarks.digits", count) }
    static var pageMarksHeader: String { tr("pagemarks.header") }
    static var pageMarksFooter: String { tr("pagemarks.footer") }
    static var pageMarksHeaderPlaceholder: String { tr("pagemarks.header.placeholder") }
    static var pageMarksFooterPlaceholder: String { tr("pagemarks.footer.placeholder") }
    static var pageMarksNote: String { tr("pagemarks.note") }
}
