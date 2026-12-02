import Foundation

/// Saving pictures to Photos. The keys are the block marked "Save to Photos"
/// in the en/fr/es `Localizable.strings`.
extension L10n {
    /// The export sheet's destination tile.
    static var photosDestination: String { tr("photos.destination") }
    static var photosAdded: String { tr("photos.added") }
    static var photosDenied: String { tr("photos.denied") }
    static var photosFailed: String { tr("photos.failed") }
    /// Why the tile is off while the export would be one ZIP.
    static var photosArchive: String { tr("photos.archive") }
}
