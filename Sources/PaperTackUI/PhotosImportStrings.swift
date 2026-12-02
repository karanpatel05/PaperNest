import Foundation

/// Import from Files or Photos, and a video saved back to Photos. The keys
/// are the block marked "Photos import" in the en/fr/es `Localizable.strings`.
extension L10n {
    /// The Files picker, beside Photos… in the Import menu.
    static var importFromFiles: String { tr("import.files") }
    static var fileSaveToPhotos: String { tr("file.saveToPhotos") }
}
