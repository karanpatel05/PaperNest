import Foundation

/// Recordings found by what was said in them. The keys are the block marked
/// "Transcript search" in the en/fr/es `Localizable.strings`.
extension L10n {
    /// The search results section of recordings.
    static var searchInRecordings: String { tr("search.inRecordings") }
    /// Where a recording's hit was found: in what it says.
    static var searchSourceSpoken: String { tr("search.source.spoken") }
    static var searchSpokenHint: String { tr("search.spoken.hint") }
}
