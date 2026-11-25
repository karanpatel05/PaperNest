import Foundation

/// Files attached inside PDFs. Their keys are the block marked "PDF
/// attachments" in the en/fr/es `Localizable.strings`; `LocalizationTests`
/// reads this file too.
extension L10n {
    static var attachmentsTitle: String { tr("attachments.title") }
    static var attachmentsEmpty: String { tr("attachments.empty") }
    static var attachmentsEmptyDetail: String { tr("attachments.empty.detail") }
    static var attachmentsMissing: String { tr("attachments.missing") }
    static var attachmentsOnFile: String { tr("attachments.onFile") }
    static func attachmentsOnPage(_ number: Int) -> String { tr("attachments.onPage", number) }
    static func attachmentsFrom(_ file: String) -> String { tr("attachments.from", file) }
    static var attachmentsSize: String { tr("attachments.size") }
    static var attachmentsModified: String { tr("attachments.modified") }
    static var attachmentsPlace: String { tr("attachments.place") }
    static var attachmentsSource: String { tr("attachments.source") }
    static var attachmentsOpen: String { tr("attachments.open") }
    static var attachmentsShare: String { tr("attachments.share") }
    static var attachmentsSave: String { tr("attachments.save") }
    static var attachmentsAdd: String { tr("attachments.add") }
    static var attachmentsAdded: String { tr("attachments.added") }
    static var attachmentsAddFailed: String { tr("attachments.addFailed") }
    static var attachmentsRestricted: String { tr("attachments.restricted") }
    static var attachmentsNotOnDevice: String { tr("attachments.notOnDevice") }
    static var attachmentsTooLarge: String { tr("attachments.tooLarge") }
    static var attachmentsUnreadable: String { tr("attachments.unreadable") }
    static var attachmentsNote: String { tr("attachments.note") }
}
