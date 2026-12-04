# Third-party software and notices (draft)

**Status:** draft, 2026-12-04, from `project.yml`, `Package.swift`, the resolved package versions and the bundled resources at `f9577a2`. Have a lawyer confirm the licence terms before release. This list must be updated whenever a dependency or bundled asset changes.

## In the iPhone and iPad app only

Both come in through Swift Package Manager in `project.yml`, on the `PaperTack-iOS` target only. They are never in `Package.swift`, so the Mac app and `swift test` don't include them.

| Component | Version | How it is pinned |
|---|---|---|
| Google Mobile Ads SDK | **13.13.0** | `project.yml` → `packages.GoogleMobileAds`, `url: https://github.com/googleads/swift-package-manager-google-mobile-ads.git`, `exactVersion: "13.13.0"` |
| Google User Messaging Platform (UMP) SDK | **3.1.0** | Pulled in by the Mobile Ads package, whose `Package.swift` accepts any UMP from 1.1.0 up to 4.0.0. 3.1.0 is what this Mac resolved (`PaperTack.xcodeproj/…/Package.resolved`). **It is not pinned in the repository:** the generated project, and with it `Package.resolved`, is git-ignored, so another machine or a later resolve can pick a newer 3.x. To fix it, pin UMP in `project.yml` or keep a committed `Package.resolved`. |

**Terms that apply** (Google's pages, read 2026-12-04):

- **The SDK binaries.** Google's [Mobile Ads SDK download page](https://developers.google.com/admob/ios/download) says use of the SDK is governed by the [Google Developers Site Terms of Service](https://developers.google.com/terms/site-terms). Google's [AdMob terms page for developers](https://developers.google.com/admob/terms) says use is subject to the terms governing your use of AdMob.
- **AdMob itself:** the [AdMob & AdSense terms](https://adsense.google.com/adsense/terms). The version depends on the billing country, so choose the US or Canada one.
- **The Swift package wrapper repositories** carry the Apache License 2.0 ([Mobile Ads LICENSE](https://github.com/googleads/swift-package-manager-google-mobile-ads/blob/main/LICENSE), [UMP LICENSE](https://github.com/googleads/swift-package-manager-google-user-messaging-platform/blob/main/LICENSE)). Google doesn't say that licence covers the binary SDKs, and no licence file ships inside the binaries.
- **UMP:** the [UMP download page](https://developers.google.com/admob/ios/privacy/download) points to the same Site Terms. Its sentence names the Mobile Ads SDK, which looks like a copy-paste slip on Google's side.
- **Policies the app must follow:** [AdMob program policies](https://support.google.com/admob/answer/6128543), including the rule against clicking your own ads; [Google's EU user consent policy](https://www.google.com/about/company/user-consent-policy/), for users in the EEA, UK and Switzerland; and [How Google uses information from sites or apps that use our services](https://policies.google.com/technologies/partner-sites), which the privacy policy links to.

Google's SDKs ship their own privacy manifests (Mobile Ads since 11.2.0, UMP since 2.3.0, per Google's release notes). What they declare is summarised in `docs/APP_PRIVACY_ANSWERS.md`.

## In both apps

| Component | Where | Licence |
|---|---|---|
| **Plus Jakarta Sans** (variable font) | `Sources/PaperTackUI/Resources/Fonts/PlusJakartaSans-Variable.ttf`, bundled in the app | SIL Open Font License 1.1. Copyright 2020 The Plus Jakarta Sans Project Authors (https://github.com/tokotype/PlusJakartaSans). The licence text is bundled beside the font as `PlusJakartaSans-OFL.txt`, which is what the OFL requires when the font is redistributed. |
| **SQLite** | The operating system's copy, linked through `import SQLite3` (`Sources/PaperTackStore/SQLite.swift`). Not bundled | Public domain; part of Apple's OS. |
| **Apple frameworks** | Part of iOS, iPadOS and macOS, used through Apple's SDK: SwiftUI, UIKit, AppKit, PDFKit, Vision, VisionKit, PencilKit, AVFoundation, Speech, CloudKit, StoreKit, WebKit, Network, LocalAuthentication, Photos and PhotosUI, and AppTrackingTransparency (iOS) | Apple's SDK terms. Nothing to redistribute. |

**No other third-party code.** `Package.swift` declares no package dependencies. The ZIP reader, DOCX writer, PDF/A writer, Wi-Fi Transfer server and every other part are PaperTack's own code.

## Not shipped

These are used to build or check the app but are not part of it:
- XcodeGen, which generates the Xcode project from `project.yml`.
- Swift Testing and XCTest.
- veraPDF, used on a developer's machine to validate PDF/A output.

## Website only (`website/`)

The landing page and the privacy, terms and support pages load three fonts from Google Fonts (`fonts.googleapis.com`): **Plus Jakarta Sans**, **Instrument Serif** and **Caveat**. All three are published on Google Fonts under the SIL Open Font License 1.1. They are not part of the apps.

Loading them sends each visitor's IP address to Google, which the privacy policy's "This website" section says. Serving the font files from the site itself would avoid that; that is the owner's choice.
