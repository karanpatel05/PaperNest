import Foundation

/// Who sees ads. The owner decided on 2026-11-13 that the free version
/// carries ads and Pro does not, and had them built on 2026-11-29.
public enum AdAudience {
    /// Whether this person sees ads (on the Mac, the Pro card in their place).
    ///
    /// - `canPurchasePro`: Pro can actually be bought. Without it nobody sees
    ///   an ad, because nobody could buy their way out of it. Builds with no
    ///   product IDs show none.
    /// - `entitlementsLoaded`: StoreKit has answered once. Until then a
    ///   paying user would see a banner at launch.
    /// - `hasPro`: Pro access now, trial and billing grace included.
    public static func seesAds(canPurchasePro: Bool, entitlementsLoaded: Bool, hasPro: Bool) -> Bool {
        canPurchasePro && entitlementsLoaded && !hasPro
    }
}

/// How often a full-screen ad may follow an export: at most once every
/// `minimumInterval`, counted from the last one shown (owner, 2026-11-29: "at
/// most once every few minutes").
public struct InterstitialPacing: Equatable, Sendable {
    public static let minimumInterval: TimeInterval = 5 * 60

    /// When the last full-screen ad was shown, if ever.
    public var lastShown: Date?

    public init(lastShown: Date? = nil) {
        self.lastShown = lastShown
    }

    public func allows(at now: Date) -> Bool {
        guard let lastShown else { return true }
        let elapsed = now.timeIntervalSince(lastShown)
        // A "last shown" in the future means the clock was set back. Waiting
        // for it would hold ads off for as long as the clock moved, so it
        // counts as long ago.
        return elapsed < 0 || elapsed >= Self.minimumInterval
    }

    public mutating func recordShown(at now: Date) {
        lastShown = now
    }
}

/// The AdMob ad units a build uses, or none.
public struct AdUnits: Equatable, Sendable {
    public var banner: String
    public var interstitial: String

    public init(banner: String, interstitial: String) {
        self.banner = banner
        self.interstitial = interstitial
    }

    /// Google's published sample app ID, from Google's iOS examples
    /// (googleads-mobile-ios-examples). `Config/Base.xcconfig` uses it until
    /// the owner's AdMob app exists, because the SDK needs an app ID in
    /// Info.plist.
    public static let googleSampleAppID = "ca-app-pub-3940256099942544~1458002511"
    /// The publisher every Google sample and test ID belongs to.
    static let googleSamplePublisher = "ca-app-pub-3940256099942544"
    /// Google's test ad units (the adaptive banner and the interstitial from
    /// the same examples). They always fill, never pay, and are safe to tap.
    public static let googleTest = AdUnits(banner: "ca-app-pub-3940256099942544/2435281174",
                                           interstitial: "ca-app-pub-3940256099942544/4411468910")

    /// What kind of build asks for ads, and what its developer asked for.
    public enum Build: Equatable, Sendable {
        /// App Store and TestFlight: the owner's units or none. Launch
        /// options are never read.
        case release
        /// A development build. `testUnits` is `-PaperTackDebugAds YES`,
        /// `liveUnits` is `-PaperTackDebugLiveAds YES`.
        case debug(testUnits: Bool, liveUnits: Bool)
    }

    /// The units to request, or nil for no ads at all, in which case the SDK
    /// is never started.
    ///
    /// - The owner's own need a real app ID (not Google's sample) and both
    ///   units, none of them Google's test publisher. With one missing, an ad
    ///   would be requested under the wrong account or not at all, so none is.
    /// - A release build uses the owner's own, or none.
    /// - A debug build never asks for live ads unless told to by name
    ///   (`liveUnits`): a debug build on the owner's own iPhone or iPad would
    ///   otherwise show live ads, and a tap there risks the AdMob account
    ///   (PM, 2026-12-04). Where the owner's units would have been used,
    ///   Google's test units are used instead. `testUnits` asks for the test
    ///   units with whatever valid app ID the build has, and wins over
    ///   `liveUnits`. With neither and no units of the owner's, no ads, as before.
    public static func resolve(appID: String?, banner: String?, interstitial: String?, build: Build) -> AdUnits? {
        guard let appID = clean(appID), isAppID(appID) else { return nil }
        let owners = ownersUnits(appID: appID, banner: banner, interstitial: interstitial)
        switch build {
        case .release:
            return owners
        case .debug(let testUnits, let liveUnits):
            if testUnits { return googleTest }
            if liveUnits { return owners }
            return owners == nil ? nil : googleTest
        }
    }

    private static func ownersUnits(appID: String, banner: String?, interstitial: String?) -> AdUnits? {
        guard !appID.hasPrefix(googleSamplePublisher),
              let banner = clean(banner), isUnitID(banner), !banner.hasPrefix(googleSamplePublisher),
              let interstitial = clean(interstitial), isUnitID(interstitial),
              !interstitial.hasPrefix(googleSamplePublisher) else { return nil }
        return AdUnits(banner: banner, interstitial: interstitial)
    }

    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// `ca-app-pub-<digits>~<digits>`. An unexpanded `$(PAPERTACK_…)` build
    /// setting, or anything else, is not one.
    static func isAppID(_ value: String) -> Bool { matches(value, separator: "~") }

    /// `ca-app-pub-<digits>/<digits>`.
    static func isUnitID(_ value: String) -> Bool { matches(value, separator: "/") }

    private static func matches(_ value: String, separator: Character) -> Bool {
        let prefix = "ca-app-pub-"
        guard value.hasPrefix(prefix) else { return false }
        let parts = value.dropFirst(prefix.count).split(separator: separator, omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }
    }
}

/// Apple's App Tracking Transparency answer, as PaperTackCore sees it.
public enum AdTrackingPermission: Sendable, CaseIterable {
    case authorized, denied, restricted, notDetermined
}

/// Personalised ads or not. Owner, 2026-12-04 ("Yes, non-personalised"):
/// someone who has not allowed tracking gets non-personalised ads.
public enum AdPersonalization {
    /// Personalised ads only when tracking is allowed. Denied, restricted,
    /// and not asked yet (the prompt not shown, or not answered) all mean
    /// non-personalised. Where Google's consent form applies (EEA, UK,
    /// Switzerland), its answer still governs; this can only narrow it.
    public static func nonPersonalizedOnly(tracking: AdTrackingPermission) -> Bool {
        tracking != .authorized
    }

    /// The extra parameters for every banner and full-screen ad request:
    /// Google's `npa=1` asks for non-personalised ads. Kept alongside
    /// `treatment` below, which is the control Google documents today.
    public static func requestParameters(tracking: AdTrackingPermission) -> [String: String] {
        nonPersonalizedOnly(tracking: tracking) ? ["npa": "1"] : [:]
    }

    /// Google's Publisher Privacy Treatment, set on the SDK's request
    /// configuration before each request (`publisherPrivacyPersonalizationState`).
    public enum Treatment: Equatable, Sendable {
        /// Google's default treatment: personalised where tracking and consent
        /// allow it. Never `.enabled`, which could press past a consent answer.
        case standard
        /// Personalisation off for every ad request.
        case disabled
    }

    public static func treatment(tracking: AdTrackingPermission) -> Treatment {
        nonPersonalizedOnly(tracking: tracking) ? .disabled : .standard
    }
}

/// Debug launch options for Google's ads.
public enum AdDebugOptions {
    /// `-PaperTackDebugAdsTestDevices <id>,<id>`: the device IDs Google's SDK
    /// and its consent form print in Xcode's console the first time they run
    /// on a real device. Registered, that iPhone or iPad gets test ads, and
    /// the consent form's debug geography works on it. Commas or spaces
    /// separate them; repeats and blanks are dropped.
    public static func testDeviceIdentifiers(_ value: String?) -> [String] {
        guard let value else { return [] }
        var seen = Set<String>()
        return value.split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map(String.init)
            .filter { seen.insert($0).inserted }
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
