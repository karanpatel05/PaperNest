import Foundation

/// Document Properties. Their keys are the block marked "Document
/// properties" in the en/fr/es `Localizable.strings`; `LocalizationTests`
/// reads this file too.
extension L10n {
    static var propertiesMenu: String { tr("properties.menu") }
    static var propertiesTitle: String { tr("properties.title") }
    static var propertiesDocument: String { tr("properties.document") }
    static var propertiesName: String { tr("properties.name") }
    static var propertiesPageSize: String { tr("properties.pageSize") }
    static var propertiesPageSizeVaries: String { tr("properties.pageSize.varies") }
    static var propertiesPictures: String { tr("properties.pictures") }
    static var propertiesPaper: String { tr("properties.paper") }
    static var propertiesLibrarySize: String { tr("properties.librarySize") }
    static var propertiesAdded: String { tr("properties.added") }
    static var propertiesModified: String { tr("properties.modified") }
    static var propertiesSource: String { tr("properties.source") }
    static func propertiesSourceNumbered(_ number: Int) -> String { tr("properties.source.numbered", number) }
    static var propertiesFile: String { tr("properties.file") }
    static var propertiesFileSize: String { tr("properties.fileSize") }
    static var propertiesPDFTitle: String { tr("properties.pdfTitle") }
    static var propertiesAuthor: String { tr("properties.author") }
    static var propertiesSubject: String { tr("properties.subject") }
    static var propertiesKeywords: String { tr("properties.keywords") }
    static var propertiesCreator: String { tr("properties.creator") }
    static var propertiesProducer: String { tr("properties.producer") }
    static var propertiesCreated: String { tr("properties.created") }
    static var propertiesVersion: String { tr("properties.version") }
    static var propertiesSecurity: String { tr("properties.security") }
    static var propertiesSecurityNone: String { tr("properties.security.none") }
    static var propertiesEncrypted: String { tr("properties.security.encrypted") }
    static var propertiesPrinting: String { tr("properties.printing") }
    static var propertiesCopying: String { tr("properties.copying") }
    static var propertiesAllowed: String { tr("properties.allowed") }
    static var propertiesNotAllowed: String { tr("properties.notAllowed") }
    static var propertiesNoPDF: String { tr("properties.noPDF") }
    static var propertiesNotOnDevice: String { tr("properties.notOnDevice") }
    static var propertiesUnreadable: String { tr("properties.unreadable") }
    static var propertiesLocked: String { tr("properties.locked") }
    // The block "Document description": the description the person sets.
    static var propertiesDescription: String { tr("properties.description") }
    static var propertiesDescriptionFooter: String { tr("properties.description.footer") }
    static var propertiesNotSet: String { tr("properties.notSet") }
    static var propertiesKeywordsPrompt: String { tr("properties.keywords.prompt") }
    static var propertiesSaveFailed: String { tr("properties.saveFailed") }
}
