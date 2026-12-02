import Foundation

/// The words of links on marks. Their keys are the block marked "Links on
/// marks" in the en/fr/es `Localizable.strings`; `LocalizationTests` reads
/// this file too.
extension L10n {
    static var markLinkAdd: String { tr("marklink.add") }
    static var markLinkEdit: String { tr("marklink.edit") }
    static var markLinkRemove: String { tr("marklink.remove") }
    static var markLinkAction: String { tr("marklink.action") }
    static var markLinkTitle: String { tr("marklink.title") }
    static var markLinkKind: String { tr("marklink.kind") }
    static var markLinkKindPage: String { tr("marklink.kind.page") }
    static var markLinkKindWeb: String { tr("marklink.kind.web") }
    static var markLinkDocument: String { tr("marklink.document") }
    static var markLinkThisDocument: String { tr("marklink.thisdocument") }
    static var markLinkPage: String { tr("marklink.page") }
    static func markLinkPageNumber(_ number: Int) -> String { tr("marklink.page.number", number) }
    static var markLinkNoPages: String { tr("marklink.nopages") }
    static var markLinkAddress: String { tr("marklink.address") }
    static var markLinkAddressPlaceholder: String { tr("marklink.address.placeholder") }
    static var markLinkAddressInvalid: String { tr("marklink.address.invalid") }
    static var markLinkSave: String { tr("marklink.save") }
    static var markLinkMissingTitle: String { tr("marklink.missing.title") }
    static var markLinkMissing: String { tr("marklink.missing") }
    static func markLinkToDocumentPage(_ number: Int, _ name: String) -> String {
        tr("marklink.documentpage", number, name)
    }
}
