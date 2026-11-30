import PaperNestCore
import SwiftUI

/// What an app plugs in to show ads in the free version (owner, 2026-11-29).
/// PaperNestUI links no ad SDK. The iPhone and iPad app installs Google's
/// (`Apps/iOS/Sources/GoogleAds.swift`). The Mac has none, because Google's
/// ad SDK does not run there, so the Mac shows `ProUpgradeCard` instead.
@MainActor public protocol AdService: AnyObject {
    /// The banner for the bottom of Home and the library lists. Asked for
    /// only while `Ads.seesAds` is true; it gathers consent the first time
    /// it appears.
    func banner() -> AnyView
    /// An export handed its files over and its sheet has closed: a
    /// full-screen ad may follow, if one is ready and the pacing allows it.
    func exportFinished()
    /// Whether Google's consent rules require a way back to the ad privacy
    /// choices (people in the EU, UK and Switzerland).
    var privacyChoicesRequired: Bool { get }
    /// Shows Google's privacy options form.
    func showPrivacyChoices()
}

@MainActor public enum Ads {
    /// Installed once by the app before its first scene; nil means this
    /// build shows no ads.
    public static var service: (any AdService)?

    /// Whether this person sees ads, or on the Mac the Pro card: a free user,
    /// once StoreKit has answered, and only where Pro can be bought
    /// (`AdAudience`). Reading it in a view's body follows the subscription
    /// store, so buying Pro takes the banner away at once.
    public static var seesAds: Bool { seesAds(SubscriptionStore.shared) }

    static func seesAds(_ store: SubscriptionStore) -> Bool {
        AdAudience.seesAds(canPurchasePro: store.configuration.canPurchase,
                           entitlementsLoaded: store.hasLoaded, hasPro: store.hasProAccess)
    }

    /// Called by the export sheets as they close after handing files over.
    static func exportFinished(store: SubscriptionStore = .shared) {
        guard seesAds(store) else { return }
        service?.exportFinished()
    }
}

/// The bottom of Home, Folders and the library lists: Google's banner on
/// iPhone and iPad, the Pro card on the Mac, and nothing for a Pro user or
/// in a build without ads. `RootView` places it where an opened document
/// covers it.
struct LibraryAdSlot: View {
    var body: some View {
        if Ads.seesAds {
            #if os(macOS)
            ProUpgradeCard()
            #else
            // Opaque like the phone's bar: the list scrolls under the inset.
            Ads.service?.banner().background(Theme.surface)
            #endif
        }
    }
}

#if os(macOS)
/// In place of an ad on the Mac (owner, 2026-11-29: "Upgrade card on Mac").
/// Google's ad SDK does not run on the Mac and its policies do not allow its
/// web ads inside a Mac app, so this is PaperNest's own card: no ad network,
/// nothing tracked. It opens the same paywall as Profile.
struct ProUpgradeCard: View {
    @ScaledMetric(relativeTo: .headline) private var markSize: CGFloat = 22
    @State private var showPaywall = false

    var body: some View {
        HStack(spacing: 12) {
            BrandMark.image(size: markSize).foregroundStyle(Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.proTitle).font(.app(.headline)).foregroundStyle(Theme.navy)
                Text(L10n.adsProCardMessage).font(.app(.subheadline)).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(L10n.proUpgrade) { showPaywall = true }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("pro-upgrade-card-button")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.selection, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .padding(.horizontal, 24).padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pro-upgrade-card")
        .sheet(isPresented: $showPaywall) { ProPaywallView(store: .shared) }
    }
}
#endif
