import Foundation

/// A video floating over the app. The keys are the block marked "Picture in
/// Picture" in the en/fr/es `Localizable.strings`; the name is Apple's own in
/// each language.
extension L10n {
    static var pipButton: String { tr("pip.button") }
    /// Where the picture was, while it floats.
    static var pipPlaying: String { tr("pip.playing") }
    static var pipFailed: String { tr("pip.failed") }
}
