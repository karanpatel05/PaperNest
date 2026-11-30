# Google ads in the free version (design, 2026-11-29)

## Intent

The owner, 2026-11-29: "implement Google ads on all three PaperNest apps". This acts on their 2026-11-13 decision
("ads in free version", "no ads for paid users"), which was left for later at the time. Ads are for people who
don't have Pro. Pro removes them.

The owner's answers, 2026-11-29:

- **Mac:** "Upgrade card on Mac". Google's ad SDK (AdMob) runs only on iPhone and iPad, and Google doesn't
  allow its ads inside a Mac app. So the Mac shows a small PaperNest Pro card in the same spot, which opens the
  paywall. No ad network and no tracking on the Mac.
- **Placement on iPhone and iPad:** "Banner + export full-screen". A banner at the bottom of Home and the
  library lists, plus a full-screen ad after a finished export, at most once every few minutes.
- **Tracking:** "Personalised, with prompt". Apple's "Allow tracking?" prompt is shown at a sensible moment.
  People who decline get non-personalised ads.

## Goals, non-goals, anti-goals

- Goals: Google ads for free users on iPhone and iPad, and an upgrade card for free users on the Mac.
- Non-goals: rewarded ads, ads in documents, ads on the scanner, analytics.
- Anti-goals:
  - an ad someone cannot remove (no ads while Pro can't be bought);
  - an ad over a document, the scanner, the share sheet or the save panel;
  - a Pro user seeing an ad, even for a moment at launch;
  - the tracking prompt or consent form over the welcome screen, the first Pro offer or the app lock.

## Approaches considered

1. **The SDK in the iOS app target only, behind a seam in PaperNestUI (chosen).** `GoogleMobileAds` is an
   iOS-only binary package. Kept out of `Package.swift`, it never reaches `swift test`, the Command Line Tools
   Mac build or `build-mac-app.sh`. `PaperNestUI` has an `AdService` protocol with no ad code. The iOS app
   installs the Google implementation at launch.
2. The SDK as a `PaperNestUI` dependency, conditional on iOS. Rejected: SwiftPM resolves and downloads it for
   every build on every platform, and the Mac and test builds depend on Google's servers.
3. AdSense in a web view on the Mac. Rejected: Google's policies don't allow it in a desktop app.

## Design

- **Who sees ads** (`AdAudience`, PaperNestCore): someone without Pro, once entitlements have loaded, and only
  when Pro can actually be bought (`SubscriptionConfiguration.canPurchase`). Today's build has no product IDs,
  so nobody sees ads until the owner sets up App Store Connect. The same rule decides the Mac card.
- **Pacing** (`InterstitialPacing`, PaperNestCore): at most one full-screen ad every 5 minutes. The time of the
  last one is a UserDefaults preference, not library data. A clock moved backwards doesn't block ads forever.
- **Seam** (`Ads`, PaperNestUI): `Ads.service` (nil by default). The banner slot is `LibraryAdSlot`. After a
  successful export, the export sheet calls `Ads.exportFinished()` from its `onDisappear`, so the ad comes
  after the sheet is gone.
- **Banner placement** (`RootView` only): on iPhone, above the Home/Notes/Scan/Files bar, under the same rule
  that hides that bar (nothing open, not selecting). On iPad and the Mac, at the bottom of the detail column's
  root (Home, Folders, a library list), so an opened document covers it. Hidden while selecting items.
- **Google implementation** (`Apps/iOS/Sources`), in this order:
  1. When the banner slot first appears for an eligible user and the app is active, request UMP consent info
     and show the consent form if required (EU, UK, Switzerland).
  2. If it isn't decided yet, ask Apple's tracking prompt.
  3. Call `MobileAds.shared.start()`.
  4. Load the banner (Google's 320×50, or 728×90 where the column is that wide, as the owner was offered a small banner) and preload one interstitial.

  If UMP says ads can't be requested, nothing is requested. When Pro is bought, the banner goes away at once
  and the interstitial is dropped. Profile shows "Ad Privacy Choices" when UMP says a way to change them is
  required.
- **IDs:**
  - `GADApplicationIdentifier` comes from `PAPERNEST_ADMOB_APP_ID` in `Config/Base.xcconfig`. It defaults to
    Google's published sample app ID, because the SDK needs one in Info.plist.
  - Ad unit IDs come from `PAPERNEST_ADMOB_BANNER_UNIT` and `PAPERNEST_ADMOB_INTERSTITIAL_UNIT`, which are
    empty by default. Empty means no ads, and the SDK is never started.
  - Debug builds take `-PaperNestDebugAds YES`, which uses Google's test ad units (from Google's examples
    repo). A release build refuses Google's sample app ID.
- **Info.plist:** `GADApplicationIdentifier`, `NSUserTrackingUsageDescription` (en/fr/es in
  `InfoPlist.strings`), and Google's 50 `SKAdNetworkItems` (from Google's examples repo, 2026-11-29).
- **Privacy text:**
  - `settings.privacy` becomes true on every platform and tier: documents are processed on the device, and
    their contents are never used for ads or tracking.
  - The shared privacy manifest stays as it is, because the Mac doesn't track. Google's SDK ships its own
    manifest.
  - The App Store privacy label is the owner's to update (documented in `RELEASE_CHECKLIST.md`).
- **Not touched:** `CLAUDE_CODE_PROMPT.md` (the brief; its "no advertising SDK in the first implementation"
  line is superseded by the owner's decision and recorded in `PRODUCT_SPEC.md`).

## Left to the owner

- AdMob account: the app's ID and two ad units (banner, interstitial). Without them, nobody sees ads.
- An `app-ads.txt` on the developer website.
- The App Store privacy label.
- Optionally, a tracking explainer message in AdMob's Privacy & messaging.
