# App Privacy answers for App Store Connect (draft)

**Status:** draft for the owner, written 2026-12-04 from the code at `f9577a2` and from Apple's and Google's pages read the same day. These are proposed answers, not legal advice. Re-check them against the current pages and the shipped build before you submit, and whenever the Google SDK version changes.

## Read this first: one set of answers per app record

App Store Connect takes **one** set of App Privacy answers per app, for all its platforms. The answers must cover the platform that collects the most ([Manage app privacy](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/)). PaperTack's iOS and macOS apps share one bundle ID for universal purchase (`docs/APPLE_SETUP.md` §1), so they are expected to be one app record. Then:

- The label shown on the App Store, including on the Mac listing, is the **iOS/iPadOS answers** below, because the iOS app carries Google's ad SDK.
- The **Mac answers** below are what the Mac app alone does. They matter only if the Mac app ends up as a separate app record, and they are useful for review notes.

## How "collected" is decided here

From [Apple's App Privacy Details page](https://developer.apple.com/app-store/app-privacy-details/):

- **Collected** means sent off the device in a way that lets you or your third-party partners access it for longer than it takes to answer the request in real time.
- Data **processed only on the device** is not collected.
- You must declare what **third-party SDKs in your app** collect, Google's included, even if you don't use the data yourself.
- You are not responsible for disclosing data **Apple** collects.
- Data typed into or exchanged with websites in a web view needn't be declared when the app is just letting the user browse the open web.

**Your own iCloud (CloudKit private database).** Apple's privacy pages say nothing specific about it. CloudKit's documentation says a user's private database is readable and writable only by that user by default and counts against their iCloud storage. It also says data in it "isn't visible in the developer portal" ([privateCloudDatabase](https://developer.apple.com/documentation/cloudkit/ckcontainer/privateclouddatabase); [CKDatabase.Scope.private](https://developer.apple.com/documentation/cloudkit/ckdatabase/scope/private)). PaperTack has no server and no other way to read it.

- **Proposed: not collected.** The developer and partners never get access to it.
- **This is a judgement, not something Apple has stated.** Two Apple forum threads asking exactly this have no answer ([710456](https://developer.apple.com/forums/thread/710456), [748867](https://developer.apple.com/forums/thread/748867)).
- **Owner decision:** keep "not collected" for content synced through the user's private iCloud database, or declare it under User Content → App Functionality to be cautious.

## What PaperTack's own code sends anywhere (verified in the code)

| Data | Where it goes | Collected? |
|---|---|---|
| The library: documents, pages, ink, typed text, files, signatures, recordings, folders, document descriptions | Stays on the device (`LibraryStore`, Application Support). With sync on, also in the user's private iCloud database (`CloudKitSyncBackend` uses `privateCloudDatabase`), with content fields in `encryptedValues` (`CloudSchema.encryptedFields`) and files as `CKAsset`s | No (see above) |
| Recognised text, handwriting readings, transcripts | On the device only. Not sync record types (`SyncRecordType`); transcripts "not synced, by decision" (`Transcripts.swift`). Recognition uses Vision, transcription uses `SpeechAnalyzer` on the device (`Transcription.swift`) | No |
| Browser bookmarks and History | Library rows (`BrowserStore`), synced to the private database with `pageURL` and `pageTitle` encrypted. Pages load directly from websites in a non-persistent `WKWebsiteDataStore` | No |
| Wi-Fi Transfer | Local network only (`TransferServer.swift`) | No |
| Purchases | StoreKit 2 on the device. Transactions are verified locally, with no receipt server (`SubscriptionStore.swift`) | No |
| Analytics or crash reporting of our own | None in the code (no analytics, crash or telemetry framework; `Package.swift` has no package dependencies) | No |
| Ads (iOS free version only) | Google Mobile Ads SDK 13.13.0 and UMP 3.1.0 (`project.yml`, `PaperTack-iOS` only). Ad requests are a plain `Request()` with no keywords or content URLs (`GoogleAds.swift`), so nothing from documents goes to Google | **Yes, by Google** (below) |

## iOS and iPadOS app

### What Google's SDKs collect

**Sources:**
- Google's [data disclosure for the Mobile Ads SDK on iOS](https://developers.google.com/admob/ios/privacy/data-disclosure). It covers collection "as of 13.12.0"; the 13.13.0 [release notes](https://developers.google.com/admob/ios/rel-notes) list no privacy change. It lists six categories but does not say which are linked or used for tracking.
- The `PrivacyInfo.xcprivacy` files inside the 13.13.0 and 3.1.0 binaries. These give linked and tracking values. They were read from the downloads named in each package's `Package.swift`:
  - [googlemobileadsios-spm-13.13.0.zip](https://dl.google.com/googleadmobadssdk/9721b8258709181c/googlemobileadsios-spm-13.13.0.zip)
  - [googleusermessagingplatformios-spm-3.1.0.zip](https://dl.google.com/googleadmobadssdk/90fe6bf3b0f4ce0d/googleusermessagingplatformios-spm-3.1.0.zip)
- Google has no separate UMP disclosure page. UMP's manifest declares Coarse Location, Performance Data and Product Interaction, each for App Functionality, not linked and not tracking.

| Apple data type | Mobile Ads 13.13.0 manifest | UMP 3.1.0 manifest | What Google's page says |
|---|---|---|---|
| Identifiers → Device ID | Linked, **tracking**; Third-Party Advertising, Developer's Advertising or Marketing, Analytics | — | "advertising identifier or other app- or developer-bounded device identifiers" |
| Usage Data → Advertising Data | Linked, not tracking; same three purposes | — | Agrees |
| Usage Data → Product Interaction | Linked, not tracking; same three purposes | Not linked; App Functionality | Gives only "improve advertising performance" |
| Location → Coarse Location | Linked, not tracking; same three purposes | Not linked; App Functionality | Derived from IP address or Apple's approximate location API |
| Diagnostics → Performance Data | **Not linked**, not tracking; same three purposes | Not linked; App Functionality | **Conflict:** says "user-associated performance data" |
| Diagnostics → Crash Data | Not linked, not tracking; Analytics only | — | **Conflict:** says diagnostics may also be used for advertising |
| Diagnostics → Other Diagnostic Data | Not linked, not tracking; same three purposes | — | Not named separately |

**Related facts from Google:**
- If the user declines Apple's tracking prompt, "The Google Mobile Ads SDK doesn't send IDFA in the ad request" ([IDFA](https://developers.google.com/admob/ios/privacy/idfa)).
- Coarse location collection is on by default since 13.12.0. Ad requests are personalised by default ([targeting](https://developers.google.com/admob/ios/targeting)); PaperTack overrides that (next section). PaperTack never asks for location permission, so only the IP-derived location applies.
- The publisher first-party ID is on by default ([privacy strategies](https://developers.google.com/admob/ios/privacy/strategies)). PaperTack doesn't turn it off.


### What PaperTack asks Google for (code at `df422ee`)

Owner, 2026-12-04: "Yes, non-personalised".

- **Personalised ads only with tracking allowed.** Unless Apple's tracking status is *authorized*, before every banner and full-screen ad request PaperTack sets Google's Publisher Privacy Treatment to `.disabled`, which "turns off ads personalization for all ad requests" ([targeting](https://developers.google.com/admob/ios/targeting)). It also adds `npa=1` to the request (`AdPersonalization`, `GoogleAds.request()`, since the follow-up to `df422ee`). When tracking is allowed, the treatment is Google's default, never a forced "personalised".
  - Denied, restricted and not yet answered all count as not allowed.
  - The status is read again for every request, so a change in Settings applies to the next ad.
- **Google's consent form still governs** where it applies (EEA, UK, Switzerland). PaperTack's rule can only narrow what the user chose there, never widen it.
- **No ads for Pro, and none on the Mac.**
  - For a Pro user the SDK never starts (`AdAudience.seesAds`).
  - The Mac target has no ad SDK.
- **Debug builds** request Google's test units unless launched with `-PaperTackDebugLiveAds YES` (`AdUnits.resolve`). Release builds use the owner's units or none. This doesn't affect the label.
- **Effect on the answers: none.** Google says non-personalised ads aren't based on past behaviour and don't use identifiers to choose ads. It also says they still use them for frequency capping and aggregated reporting ([Google: personalised and non-personalised ads](https://support.google.com/admob/answer/7676680)). So the SDK still collects the same types, and Device ID is still used for tracking for people who allow it. The table below stays as it is.
- **For the engineers: `npa=1` isn't on Google's current iOS pages.** Neither the EU consent page ([Mobile Ads SDK for iOS: EU consent](https://developers.google.com/admob/ios/eu-consent)) nor the targeting page mentions it (both read 2026-12-04).
  - The targeting page instead offers the Publisher Privacy Treatment API: `publisherPrivacyPersonalizationState` set to `.disabled` "turns off ads personalization for all ad requests" ([targeting](https://developers.google.com/admob/ios/targeting)).
  - **Done (2026-12-04, release engineer):** the code now sets `publisherPrivacyPersonalizationState` from the same decision. In SDK 13.13.0 the Swift names are `MobileAds.shared.requestConfiguration.publisherPrivacyPersonalizationState` and `PublisherPrivacyPersonalizationState` (`.default`, `.enabled`, `.disabled`). `npa=1` is kept on the request as well, which does no harm. Whether Google still honours `npa=1` on iOS is not confirmed by a current Google page.

### Proposed answers

- **Do you or your third-party partners collect data from this app?** Yes.
- **Data used to track you:** Identifiers → Device ID.

| Data type | Collected | Linked to the user | Used for tracking | Purposes |
|---|---|---|---|---|
| Identifiers → Device ID | Yes | Yes | **Yes** | Third-Party Advertising; Developer's Advertising or Marketing; Analytics |
| Usage Data → Advertising Data | Yes | Yes | No | Third-Party Advertising; Developer's Advertising or Marketing; Analytics |
| Usage Data → Product Interaction | Yes | Yes | No | Third-Party Advertising; Developer's Advertising or Marketing; Analytics; App Functionality (UMP) |
| Location → Coarse Location | Yes | Yes | No | Third-Party Advertising; Developer's Advertising or Marketing; Analytics; App Functionality (UMP) |
| Diagnostics → Performance Data | Yes | **Yes** (cautious: Google's page says "user-associated"; its manifest says not linked) | No | Third-Party Advertising; Developer's Advertising or Marketing; Analytics; App Functionality (UMP) |
| Diagnostics → Crash Data | Yes | No | No | Analytics; Third-Party Advertising (cautious: Google's page says diagnostics may be used for advertising; its manifest says Analytics only) |
| Diagnostics → Other Diagnostic Data | Yes | No | No | Third-Party Advertising; Developer's Advertising or Marketing; Analytics |
| Everything else: Contact Info, Health and Fitness, Financial Info, Precise Location, Sensitive Info, Contacts, User Content, Browsing History, Search History, User ID, Purchases, Other Data | **No** | — | — | — |

Notes on these answers:

- **Developer's Advertising or Marketing.** PaperTack shows no ads of its own and sends no marketing. Google's manifest lists this purpose anyway. Keeping it matches what Xcode's privacy report will show for the SDK. Dropping it is defensible. **Owner decision.**
- **Where Google's page and manifest disagree**, the table above takes the more cautious answer, so the label doesn't promise less than Google's page describes.
- **Pro users** don't get the SDK started (`AdAudience.seesAds`, `GoogleAds.prepare()`). The label still has to describe the free app.
- **Purchases → Purchase History: not collected.** StoreKit runs on the device and no purchase data leaves it through PaperTack. Apple's own records of the purchase are Apple's ([App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/)).
- **User Content (photos, audio, other content) and Browsing History: not collected.** They stay on the device or in the user's private iCloud; see "How collected is decided" above.
- **App Tracking Transparency:** the free app shows Apple's prompt after Google's consent step, never at launch, and never to a Pro user (`GoogleAds.gatherConsentThenStart`). Declining changes nothing in the app, which keeps to [guideline 5.1.2(i)](https://developer.apple.com/app-store/review/guidelines/#5.1.2) ("must not require" tracking to unlock features). The only effect is that its ads are requested as non-personalised (Google's Publisher Privacy Treatment `.disabled`, plus `npa=1`), as they are for anyone who hasn't allowed tracking.

### Privacy Choices URL (optional field)

App Store Connect offers an optional User Privacy Choices URL ([App privacy reference](https://developer.apple.com/help/app-store-connect/reference/app-information/app-privacy/)). If used, point it to the privacy policy's Ads section (`privacy.html#ads`) once it is hosted.

## Mac app

The Mac target has no ad SDK (`project.yml`: `PaperTack-macOS` depends only on `PaperTackUI`). Its own code sends nothing to the developer or a partner.

- **Do you or your third-party partners collect data from this app?** **No** ("Data Not Collected"), on the same private-iCloud reasoning as above.
- **Tracking:** none.

If the Mac app shares the iOS app record, which is expected, the iOS answers above are what users see for it too.

## Checked against `Apps/Shared/PrivacyInfo.xcprivacy`

The manifest is shared by both apps. Results:

| Manifest entry | Matches the answers? | Note |
|---|---|---|
| `NSPrivacyCollectedDataTypes` empty | **Yes** for PaperTack's own code, and for the Mac | Google's SDKs declare their own collected types in their own manifests, which Xcode adds to the iOS app's privacy report. |
| `NSPrivacyTracking` false | **Yes; resolved 2026-12-04 (release engineer)** | The manifest describes PaperTack's own code, which contacts no tracking domain, on both platforms. On iOS the tracking is inside Google's SDK. Google's 13.13.0 manifest sets no top-level `NSPrivacyTracking`, but it marks **Device ID as collected for tracking** (`NSPrivacyCollectedDataTypeTracking` true). The archive's privacy report adds that in, so it should show tracking for the iOS app; this is expected, not yet seen. Step 1 below has you check it. **Why not true here:** Apple says that when `NSPrivacyTracking` is true "you need to provide a list of internet domains", and that without tracking permission "network requests to these domains fail". PaperTack has no tracking domain of its own to list. Listing Google's ad domains would block the non-personalised ads that people who decline tracking get (owner, 2026-12-04). **For the owner, a confirmation, not a blocker:** if Apple's review or Apple's guidance reads `NSPrivacyTracking` as covering embedded SDKs, the change would be an iOS-only manifest. It still couldn't list Google's domains. |
| `NSPrivacyTrackingDomains` empty | Yes | Nothing to list (see above). |
| Required-reason APIs: FileTimestamp C617.1, SystemBootTime 35F9.1, DiskSpace E174.1, UserDefaults CA92.1 | Not part of the questionnaire | Google's 13.13.0 manifest separately declares SystemBootTime 35F9.1, UserDefaults CA92.1 and DiskSpace E174.1; UMP declares UserDefaults CA92.1. Checked against PaperTack's code on 2026-12-04 in both directions: every category the code uses is declared, and each declared one is used (TEST_MATRIX "Privacy manifest and logs"). `docs/APPLE_SETUP.md` §5 now lists DiskSpace E174.1 too. |

## Before you submit

1. Archive the iOS app in Xcode and open the generated privacy report (Organizer → the archive → Generate Privacy Report). Check it lists Google's types as in the table above.
2. Re-read Google's data disclosure page for the SDK version you ship.
3. Decide the three owner questions above: private iCloud as not collected; keeping Developer's Advertising or Marketing; the cautious answers for Performance and Crash Data.
4. Make sure the privacy policy (`website/privacy.html`) says the same as the label.
