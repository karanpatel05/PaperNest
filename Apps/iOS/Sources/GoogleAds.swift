import AppTrackingTransparency
import GoogleMobileAds
import os
import PaperTackCore
import PaperTackUI
import SwiftUI
import UIKit
import UserMessagingPlatform

/// Google's ads in the free version on iPhone and iPad. Owner, 2026-11-29:
/// a banner under Home and the library lists, a full-screen ad after a
/// finished export at most once every five minutes, and Apple's tracking
/// prompt. Owner, 2026-12-04: ads are personalised only when tracking is
/// allowed (`AdPersonalization`); everyone else's are non-personalised.
///
/// Nothing here runs for a Pro user or in a build without AdMob ad units.
/// PaperTackUI asks for the banner only while `Ads.seesAds`, and `install`
/// installs nothing without units (`AdUnits.resolve`), so the SDK is never
/// started and no consent form or tracking prompt is ever shown.
@MainActor @Observable
final class GoogleAds: NSObject, AdService {
    /// When the last full-screen ad was shown: a preference, not library data.
    static let lastShownKey = "PaperTackAdsInterstitialLastShown"
    /// Google: a loaded full-screen ad expires after an hour.
    static let interstitialLifetime: TimeInterval = 55 * 60
    private static let log = Logger(subsystem: "PaperTack", category: "Ads")

    let units: AdUnits
    /// Google's consent allows asking for ads, and the SDK has started.
    private(set) var isReady = false
    private(set) var privacyChoicesRequired = false
    @ObservationIgnored private let isLocked: @MainActor () -> Bool
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var interstitial: InterstitialAd?
    @ObservationIgnored private var interstitialLoadedAt: Date?
    @ObservationIgnored private var isLoadingInterstitial = false

    /// Installs Google's ads when this build has AdMob ad units
    /// (`Config/Base.xcconfig`). A debug build never requests live ads unless
    /// launched with `-PaperTackDebugLiveAds YES`: where the owner's units
    /// would be used it uses Google's test units, and `-PaperTackDebugAds YES`
    /// asks for them with any app ID (`AdUnits.resolve`). `isLocked` is the
    /// app lock: nothing is shown over it.
    static func install(isLocked: @escaping @MainActor () -> Bool) {
        let info = Bundle.main.infoDictionary ?? [:]
        #if DEBUG
        let defaults = UserDefaults.standard
        let build = AdUnits.Build.debug(testUnits: defaults.bool(forKey: "PaperTackDebugAds"),
                                        liveUnits: defaults.bool(forKey: "PaperTackDebugLiveAds"))
        #else
        let build = AdUnits.Build.release
        #endif
        guard let units = AdUnits.resolve(appID: info["GADApplicationIdentifier"] as? String,
                                          banner: info["PaperTackAdMobBannerUnit"] as? String,
                                          interstitial: info["PaperTackAdMobInterstitialUnit"] as? String,
                                          build: build) else { return }
        Ads.service = GoogleAds(units: units, isLocked: isLocked)
    }

    init(units: AdUnits, isLocked: @escaping @MainActor () -> Bool) {
        self.units = units
        self.isLocked = isLocked
    }

    func banner() -> AnyView { AnyView(GoogleBannerSlot(ads: self)) }

    // MARK: - Consent, tracking, start

    /// Once per launch, when the banner first appears for someone who sees
    /// ads. First Google's consent, with its form where the law needs one
    /// (EU, UK, Switzerland). Then Apple's tracking prompt, if it was never
    /// answered. Then the SDK, and a full-screen ad loaded for later. Each
    /// prompt waits until nothing else is on screen.
    func prepare() {
        guard preparation == nil else { return }
        preparation = Task { await gatherConsentThenStart() }
    }

    private func gatherConsentThenStart() async {
        let consent = ConsentInformation.shared
        let parameters = RequestParameters()
        #if DEBUG
        Self.applyDebugSettings(to: parameters, consent: consent)
        #endif
        do {
            // Google asks for this on every launch.
            try await consent.requestConsentInfoUpdate(with: parameters)
            await waitUntilFree()
            try await ConsentForm.loadAndPresentIfRequired(from: topViewController())
        } catch {
            // Offline, say: consent from an earlier launch still counts.
            Self.log.error("Consent: \(error.localizedDescription, privacy: .public)")
        }
        privacyChoicesRequired = consent.privacyOptionsRequirementStatus == .required
        guard consent.canRequestAds, Ads.seesAds else { return }
        if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
            await waitUntilFree()
            // Allowed or not, ads follow: declining means non-personalised ones.
            _ = await ATTrackingManager.requestTrackingAuthorization()
        }
        guard Ads.seesAds else { return }
        #if DEBUG
        let testDevices = Self.debugTestDevices
        if !testDevices.isEmpty { MobileAds.shared.requestConfiguration.testDeviceIdentifiers = testDevices }
        #endif
        Self.applyPersonalization()
        _ = await MobileAds.shared.start()
        isReady = true
        await loadInterstitial()
    }

    #if DEBUG
    /// `-PaperTackDebugAdsTestDevices <id>,<id>` (`AdDebugOptions`): the IDs
    /// Google's SDK and consent form print in Xcode's console on a real
    /// device. That device then gets test ads, and the debug geography below
    /// works on it. The Simulator is a test device already.
    private static var debugTestDevices: [String] {
        AdDebugOptions.testDeviceIdentifiers(UserDefaults.standard.string(forKey: "PaperTackDebugAdsTestDevices"))
    }

    /// `-PaperTackDebugAdsGeography EEA|regulatedUSState|other` shows the
    /// consent flow as in that place (on the Simulator, or on a device
    /// registered above), and `-PaperTackDebugAdsResetConsent YES` forgets
    /// earlier answers.
    private static func applyDebugSettings(to parameters: RequestParameters, consent: ConsentInformation) {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "PaperTackDebugAdsResetConsent") { consent.reset() }
        let place = defaults.string(forKey: "PaperTackDebugAdsGeography")
        let testDevices = debugTestDevices
        guard place != nil || !testDevices.isEmpty else { return }
        let settings = DebugSettings()
        if !testDevices.isEmpty { settings.testDeviceIdentifiers = testDevices }
        switch place {
        case "EEA": settings.geography = .EEA
        case "regulatedUSState": settings.geography = .regulatedUSState
        case "other": settings.geography = .other
        default: settings.geography = .disabled
        }
        parameters.debugSettings = settings
    }
    #endif

    /// Every banner and full-screen ad request: non-personalised unless
    /// tracking is allowed, read afresh each time because it can be changed
    /// in Settings. Two signals: Google's Publisher Privacy Treatment on the
    /// SDK's request configuration (the control Google documents), and `npa=1`
    /// on the request. Where Google's consent form applies, its answer still
    /// governs; both only ever narrow it.
    static func request() -> Request {
        applyPersonalization()
        let request = Request()
        let parameters = AdPersonalization.requestParameters(tracking: trackingPermission())
        if !parameters.isEmpty {
            let extras = Extras()
            extras.additionalParameters = parameters
            request.register(extras)
        }
        return request
    }

    /// `.disabled` unless tracking is allowed, then Google's `.default`
    /// (`AdPersonalization.treatment`). Applies to the requests that follow.
    private static func applyPersonalization() {
        let state: PublisherPrivacyPersonalizationState
        switch AdPersonalization.treatment(tracking: trackingPermission()) {
        case .standard: state = .default
        case .disabled: state = .disabled
        }
        MobileAds.shared.requestConfiguration.publisherPrivacyPersonalizationState = state
    }

    private static func trackingPermission() -> AdTrackingPermission {
        switch ATTrackingManager.trackingAuthorizationStatus {
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }

    /// Waits until the app is in front, unlocked, and nothing is presented
    /// over the library: no sheet, no first Pro offer, no lock.
    private func waitUntilFree() async {
        while !Task.isCancelled && !canInterrupt() {
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func canInterrupt() -> Bool {
        guard UIApplication.shared.applicationState == .active, !isLocked(),
              let root = keyWindow()?.rootViewController else { return false }
        return root.presentedViewController == nil
    }

    // MARK: - Full-screen ad after an export

    func exportFinished() {
        // Straight into a document at launch, before StoreKit answered, the
        // banner never appeared to start this: the pause after an export is a
        // fair moment for the consent form, and the next export can show an ad.
        guard isReady else {
            prepare()
            return
        }
        if let loadedAt = interstitialLoadedAt, Date.now.timeIntervalSince(loadedAt) > Self.interstitialLifetime {
            interstitial = nil
        }
        guard let ad = interstitial else {
            Task { await loadInterstitial() }
            return
        }
        let pacing = InterstitialPacing(lastShown: UserDefaults.standard.object(forKey: Self.lastShownKey) as? Date)
        guard pacing.allows(at: .now) else { return }
        Task {
            // The export sheet is still sliding away: the ad comes once it has
            // gone, and not at all if something else is up by then.
            for _ in 0..<10 where !canInterrupt() {
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard canInterrupt(), Ads.seesAds, interstitial === ad, let root = topViewController() else { return }
            interstitial = nil
            ad.present(from: root)
        }
    }

    private func loadInterstitial() async {
        guard isReady, interstitial == nil, !isLoadingInterstitial, Ads.seesAds else { return }
        isLoadingInterstitial = true
        defer { isLoadingInterstitial = false }
        do {
            let ad = try await InterstitialAd.load(with: units.interstitial, request: Self.request())
            ad.fullScreenContentDelegate = self
            interstitial = ad
            interstitialLoadedAt = .now
        } catch {
            Self.log.error("Interstitial: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Privacy choices

    func showPrivacyChoices() {
        Task {
            do {
                try await ConsentForm.presentPrivacyOptionsForm(from: topViewController())
            } catch {
                Self.log.error("Privacy options: \(error.localizedDescription, privacy: .public)")
            }
            privacyChoicesRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
        }
    }

    // MARK: - Windows

    private func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let windows = (active.isEmpty ? scenes : active).flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    private func topViewController() -> UIViewController? {
        var top = keyWindow()?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

extension GoogleAds: FullScreenContentDelegate {
    func adWillPresentFullScreenContent(_ ad: any FullScreenPresentingAd) {
        var pacing = InterstitialPacing()
        pacing.recordShown(at: .now)
        UserDefaults.standard.set(pacing.lastShown, forKey: Self.lastShownKey)
    }

    func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) {
        Task { await loadInterstitial() }
    }

    func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: any Error) {
        Self.log.error("Interstitial present: \(error.localizedDescription, privacy: .public)")
        Task { await loadInterstitial() }
    }
}

/// A small banner under the library (the owner was offered "one small
/// banner"): Google's 320×50 banner, or its 728×90 leaderboard where the
/// column is that wide (iPad). Google's large anchored adaptive banner pays
/// more but takes about 125 points on an iPhone, and its standard anchored
/// size is deprecated. The slot takes no room until Google's consent allows
/// an ad, keeps its room while the ad loads, and gives it back if none comes.
/// `accessibilityValue` is `waiting`, `loading`, `shown` or `empty`, for tests.
struct GoogleBannerSlot: View {
    let ads: GoogleAds
    @State private var width: CGFloat = 0
    @State private var state: BannerState = .loading

    enum BannerState: String { case loading, shown, empty }

    var body: some View {
        let size: AdSize? = width <= 0 ? nil : width >= AdSizeLeaderboard.size.width ? AdSizeLeaderboard : AdSizeBanner
        VStack(spacing: 0) {
            if ads.isReady, state != .empty, let size {
                Divider()
                BannerViewContainer(unitID: ads.units.banner, size: size) { state = $0 }
                    .frame(width: size.size.width, height: size.size.height)
                    // A new size (rotation, Split View) is a new banner.
                    .id(Int(size.size.width))
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { ads.prepare() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ad-banner")
        .accessibilityValue(ads.isReady ? state.rawValue : "waiting")
    }
}

private struct BannerViewContainer: UIViewRepresentable {
    let unitID: String
    let size: AdSize
    let report: @MainActor (GoogleBannerSlot.BannerState) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(report: report) }

    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: size)
        banner.adUnitID = unitID
        banner.delegate = context.coordinator
        banner.load(GoogleAds.request())
        return banner
    }

    func updateUIView(_ banner: BannerView, context: Context) {
        context.coordinator.report = report
    }

    @MainActor final class Coordinator: NSObject, BannerViewDelegate {
        var report: @MainActor (GoogleBannerSlot.BannerState) -> Void

        init(report: @escaping @MainActor (GoogleBannerSlot.BannerState) -> Void) {
            self.report = report
        }

        func bannerViewDidReceiveAd(_ bannerView: BannerView) { report(.shown) }

        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: any Error) {
            report(.empty)
        }
    }
}
