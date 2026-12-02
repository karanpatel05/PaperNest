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

    /// The units to request, or nil for no ads at all, in which case the SDK
    /// is never started.
    ///
    /// - `useTestAds`: debug builds only (`-PaperTackDebugAds YES`). Google's
    ///   test units, with whatever valid app ID the build has.
    /// - Otherwise the owner's own: a real app ID (not Google's sample) and
    ///   both units, none of them Google's test publisher. With one missing,
    ///   an ad would be requested under the wrong account or not at all, so
    ///   none is.
    public static func resolve(appID: String?, banner: String?, interstitial: String?, useTestAds: Bool) -> AdUnits? {
        guard let appID = clean(appID), isAppID(appID) else { return nil }
        if useTestAds { return googleTest }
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

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
