import Foundation

/// Ads in the free version. The keys are the block marked "Ads" in the
/// en/fr/es `Localizable.strings`.
extension L10n {
    /// The Mac's Pro card, under "PaperTack Pro".
    static var adsProCardMessage: String { tr("ads.proCard.message") }
    /// Profile, where Google's consent rules require a way back to the choices.
    static var adsPrivacyChoices: String { tr("ads.privacyChoices") }
}
