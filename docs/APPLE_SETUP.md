# Apple setup still required

Everything here is manual, and it all needs your Apple Developer account. Claude can't do these steps and doesn't do them on your behalf. Nothing has been registered, purchased or uploaded.

## 0. This Mac

1. Finish installing Xcode. Xcode 27.1 is in `/Applications`.
2. Accept the license and run first-launch setup. Both need your admin password:
   ```bash
   sudo xcodebuild -license accept
   ```
   ```bash
   sudo xcodebuild -runFirstLaunch
   ```
3. Check that Xcode is selected: `xcode-select -p` should print `/Applications/Xcode.app/Contents/Developer`.
4. Install an iOS Simulator runtime: Xcode > Settings > Components.
5. Install XcodeGen, then generate the project:
   ```bash
   brew install xcodegen
   ```
   ```bash
   xcodegen generate
   ```

## 1. Identity

- Pick the real bundle identifier, for example `com.yourcompany.papertack`. iOS and macOS **must use the same one** for universal purchase.
- Create `Config/Signing.local.xcconfig` (it's git-ignored) with:
  ```
  PAPERTACK_BUNDLE_ID = com.yourcompany.papertack
  PAPERTACK_TEAM_ID = ABCDE12345
  ```
- Certificates, Identifiers & Profiles: register the App ID with these capabilities:
  - **iCloud** (CloudKit), once M2 starts
  - **In-App Purchase**
- Confirm the product name "PaperTack" is available and cleared. It's a placeholder.

## 2. iCloud / CloudKit (M2)

The code is in place and iCloud is **off in every build until these steps are done**. Until then the app has no
iCloud entitlement, never creates a `CKContainer`, and Settings says sync is not available in this build.

**In the developer portal (or Xcode → Signing & Capabilities), once:**

1. Certificates, Identifiers & Profiles → Identifiers → **iCloud Containers** → add `iCloud.<bundle id>`. With the
   current local identity that is `iCloud.com.karanpatel.papertack.dev48u7v37436`. Container IDs cannot be deleted
   or renamed, so use the real bundle ID before doing this for a release.
2. On the **App ID** for the bundle ID, enable **iCloud** (CloudKit, with that container ticked) and **Push
   Notifications**. iOS and macOS share the bundle ID, so this is one App ID.
3. Let Xcode regenerate the provisioning profiles (automatic signing does it the first time each target is built
   from the Xcode UI, or `xcodebuild -allowProvisioningUpdates`).

**In this repository:** add three lines to `Config/Signing.local.xcconfig` (git-ignored), then `xcodegen generate`:

```
PAPERTACK_ICLOUD_CONTAINER = iCloud.$(PAPERTACK_BUNDLE_ID)
PAPERTACK_IOS_ENTITLEMENTS = Apps/iOS/PaperTack.iCloud.entitlements
PAPERTACK_MAC_ENTITLEMENTS = Apps/Mac/PaperTack.iCloud.entitlements
```

That gives both apps `icloud-services = CloudKit`, the container, `aps-environment` (silent pushes), and on the Mac
`network.client`. `UIBackgroundModes = remote-notification` is already in the iOS Info.plist.

**The schema.** In the Development environment CloudKit creates record types as the app first saves them, so run
the app once on a signed-in device with sync on and make one of everything (a folder, a notebook with a stroke, an
imported PDF, a file item, a saved signature, a recording in a notebook, a bookmark and a page opened in the web
browser). The types are `Folder`, `Item`, `Page`, `PageObject`, `Signature`, `Recording` (since 2026-12-01),
`WebBookmark` and `WebVisit` (since 2026-12-02) in zone
`PaperTackLibrary`, and `Original` in zone `PaperTackOriginals`. Nothing is queried, so **no indexes are
needed**. The fields `name`, `payload`, `strokes`, `fileName`, `assetName`, `link`, and since 2026-12-01 the
document description's `docTitle`, `docAuthor`, `docSubject` and `docKeywords` (on `Item`), and since 2026-12-02 the
web browser's `pageURL` and `pageTitle` (on `WebBookmark` and `WebVisit`), are written as *encrypted* fields; that
choice cannot be changed for a field once the schema is in Production. **No `Flashcard` type** (flashcards were
removed on 2026-12-04, before any Production deploy): there is nothing to create or deploy for them. If a
Development schema already has one from an earlier build, leave it out of the Production deploy.

**Production.** App Store and TestFlight builds use the Production environment, which starts **empty**: nothing
syncs for real users until the schema is deployed. CloudKit Console → the container → Deploy Schema Changes →
review → deploy. Production only ever gains types and fields; it cannot drop or rename them. This is an explicit
release step that needs your approval. Claude will not deploy it.

**Testing** needs at least two devices (or a device and a Mac) signed in to the same Apple Account, each running a
build with the three lines above. The two-device checklist is in TEST_MATRIX.

## 3. App Store Connect (M5)

- Create the app records for iOS and macOS under the same bundle ID (universal purchase).
- Create **one subscription group** containing two auto-renewable subscriptions: Pro Monthly and Pro Annual. Choose the product IDs yourself; the code reads them from configuration, never hard-coded.
- Prices (US set by the owner on 2026-12-02; the local StoreKit test file `Tests/Fixtures/PaperTack.storekit` uses the same US prices):

  | Plan | US | Canada |
  |---|---|---|
  | Monthly | $0.99 | not decided (owner) |
  | Annual | $7.99 | not decided (owner) |
  | Introductory offer | not decided (owner) | not decided (owner) |

  The brief proposed CA$5.49 / CA$34.99 alongside the old US prices, and an optional first annual term at US$19.99 / CA$26.99. That first term is now dearer than the $7.99 regular year, so it can't be used as written. In each country or region a subscription can carry only one introductory offer at a time. The app's paywall advertises a free week only if that offer is a **free, one-week trial** (`docs/PRO_SUBSCRIPTIONS.md`). The local test file has one, and it is the only kind of offer the app describes.

- Localize the subscription display names and descriptions in English, French and Spanish.
- Create Sandbox testers. For StoreKit local testing, a `.storekit` file will be added in M5.
- Paid Apps agreement, tax and banking: done by you in App Store Connect.

## 4. Pages that must exist before release

These are real URLs you host. The app won't ship placeholder links:

- Support page
- Privacy policy
- Terms of use, or Apple's standard EULA
- A private feedback channel, such as an email address or form

### Hosting (owner's choice, 2026-12-04: GitHub Pages)

- The site is published with GitHub Pages from the `gh-pages` branch, built from `website/`:
  - landing page: https://karanpatel05.github.io/PaperTack/
  - privacy policy: https://karanpatel05.github.io/PaperTack/privacy.html
  - terms of use: https://karanpatel05.github.io/PaperTack/terms.html
  - support: https://karanpatel05.github.io/PaperTack/support.html
- The privacy, terms and support pages are still **drafts**. They carry a visible draft notice, a `noindex` line and `[[OWNER: …]]` placeholders until the lawyer has reviewed them. Only then do their URLs go into:
  - `Sources/PaperTackUI/Resources/Subscriptions.plist` (`PrivacyURL`, `TermsURL`, `SupportURL`; the app accepts only `https` addresses);
  - App Store Connect (Privacy Policy URL, Support URL, Marketing URL).
- **`app-ads.txt` can't be served from this site.** AdMob reads it from the root of the developer website's domain, `https://<domain>/app-ads.txt`. That domain comes from the website named in the App Store listing (Google: https://support.google.com/admob/answer/9363762). A project site at `karanpatel05.github.io/PaperTack/` is a subpath, not a domain root. Two ways to provide it:
  - a user-site repository named `karanpatel05.github.io`, which serves `https://karanpatel05.github.io/app-ads.txt`, with that address as the developer website; or
  - a custom domain for the site, with `app-ads.txt` at its root.

  Either way, the file holds the line AdMob shows for the account's publisher ID. Publish it before linking the App Store listing in AdMob, which crawls the file within about a day.

## 5. Release-time declarations

- App Privacy questionnaire in App Store Connect. `Apps/Shared/PrivacyInfo.xcprivacy` covers PaperTack's own code. It lists no tracking and no collected data. Its required reasons are file timestamps (C617.1, files in the app container), system boot time (35F9.1, for timing events inside the app), disk space (E174.1, room to write, with an answer the person sees) and UserDefaults (CA92.1). On iOS the tracking is Google's SDK's, declared in its own manifest; the manifest's comment and `docs/APP_PRIVACY_ANSWERS.md` say why this one stays false. `PrivacyManifestTests` fails if the source starts calling a required-reason API in a category the manifest leaves out, or stops using one it declares. It can't choose the reason or keep up with additions to Apple's list, so re-check both against Apple's current list before submission.
- Export compliance (`ITSAppUsesNonExemptEncryption`). The app uses only OS-provided encryption, but you make this declaration.
- Age rating and content descriptions.

## 6. The Mac app: signing, TestFlight and notarization

**Checked on 2026-12-04** (TEST_MATRIX "The Mac app as it would ship"). `PaperTack-macOS` archives in Release from the Xcode project with no warnings. The archive is a universal (arm64 and x86_64) app with Hardened Runtime on, App Sandbox on, and exactly the entitlements its features need:

| Entitlement | What needs it |
|---|---|
| `com.apple.security.app-sandbox` | App Sandbox, required for the Mac App Store |
| `com.apple.security.files.user-selected.read-write` | Import, export, and Automatic Backup's folder |
| `com.apple.security.network.client` | The web browser and Import → Web Page… |
| `com.apple.security.network.server` | Wi-Fi Transfer |
| `com.apple.security.print` | Print |
| `com.apple.security.device.audio-input` | Record Audio |

- **Nothing else is needed.** No camera: the Mac never captures. No Photos access: the picker runs outside the app. No Downloads folder: web downloads go into the library. No Bonjour key: Wi-Fi Transfer shows its address.
- **No app-scope bookmark entitlement.** A sandboxed app with only user-selected access kept a picked folder across relaunches with a security-scoped bookmark, checked on macOS 26.6.2. So Automatic Backup needs nothing more.
- **No Hardened Runtime exceptions.** The microphone entitlement covers both the sandbox and the runtime. Every Swift package is linked into the app, so there are no frameworks of other teams to load.
- **iCloud on.** The build uses `Apps/Mac/PaperTack.iCloud.entitlements`, which adds CloudKit, the container and push notifications. `EntitlementsTests` checks both files.
- **What was not tested.** The archive was signed to run locally (ad hoc), because only you hold the distribution certificates. A build with iCloud on can't be signed without your development certificate and profile. Xcode refuses: "entitlements that require signing with a development certificate".

**Keep builds off the Desktop.** iCloud re-tags app bundles after signing, which breaks the signature (`codesign --verify` fails). Archive into Xcode's default archive folder (`~/Library/Developer/Xcode/Archives`) or under `~/Library/Caches`, never inside this checkout.

### 6a. Mac App Store and TestFlight (the first release)

App Store and TestFlight builds are **not notarized by you**: Apple checks them when they are uploaded. Notarization (6b) is only for a copy you hand out yourself.

1. **Identity.** `Config/Signing.local.xcconfig` holds the real `PAPERTACK_BUNDLE_ID` and `PAPERTACK_TEAM_ID` (section 1). Use the same bundle ID as iOS, which makes it one universal purchase. If sync ships in this release, add the three iCloud lines from section 2 and run `xcodegen generate`.
2. **Certificates.** Xcode → Settings → Accounts → your team → Manage Certificates. Add **Apple Distribution** and **Mac Installer Distribution** if they aren't there. Or let Xcode's automatic signing create them at upload.
3. **App record.** In App Store Connect, add the macOS platform to the same app record as iOS (section 3).
4. **Version.** Raise `CURRENT_PROJECT_VERSION` in `project.yml` for every upload, and `MARKETING_VERSION` for every release. Then run `xcodegen generate`.
5. **Export compliance.** Add `ITSAppUsesNonExemptEncryption` to `Apps/Mac/Info.plist` and `Apps/iOS/Info.plist` once you have made the declaration (section 5). It is `NO` if the app uses only the system's encryption. Then App Store Connect doesn't ask again for each build.
6. **Archive.** In Xcode, choose the scheme `PaperTack-macOS` and the destination "Any Mac", then Product → Archive. The archive action uses Release. The same from Terminal:
   ```bash
   xcodebuild archive -project PaperTack.xcodeproj -scheme PaperTack-macOS -destination 'generic/platform=macOS' -archivePath ~/Library/Developer/Xcode/Archives/PaperTack-macOS.xcarchive -allowProvisioningUpdates
   ```
7. **Check the signature** before you upload. `codesign -dv` should show `flags=0x10000(runtime)` and your Team ID. `--verify` should say "valid on disk" and "satisfies its Designated Requirement":
   ```bash
   codesign -dv --verbose=4 ~/Library/Developer/Xcode/Archives/PaperTack-macOS.xcarchive/Products/Applications/PaperTack.app
   ```
   ```bash
   codesign --verify --strict --deep -vvv ~/Library/Developer/Xcode/Archives/PaperTack-macOS.xcarchive/Products/Applications/PaperTack.app
   ```
   ```bash
   codesign -d --entitlements - ~/Library/Developer/Xcode/Archives/PaperTack-macOS.xcarchive/Products/Applications/PaperTack.app
   ```
   The entitlements must be the six in the table above, plus the iCloud ones if sync is on. Xcode also adds your application and team identifiers.
8. **Upload.** In Organizer (Window → Organizer), select the archive, then Distribute App → App Store Connect → Upload. App Store Connect processes the build. When it's done, add it to a TestFlight group. Mac testers install it with the TestFlight app for Mac.

### 6b. Outside the App Store: Developer ID and notarization (only for a direct download)

Skip this unless you also want people to download the Mac app from your website.

1. **Certificate.** Create a **Developer ID Application** certificate: Certificates, Identifiers & Profiles → Certificates → +, or Xcode → Settings → Accounts → Manage Certificates. The Account Holder can always create it; an Admin can only if given access to cloud-managed Developer ID certificates. With iCloud on, a Developer ID build also needs a Developer ID provisioning profile that includes the container.
2. **Archive** as in 6a, step 6. In Organizer, choose Distribute App → Direct Distribution. Xcode signs with Developer ID, uploads the app to Apple's notary service, and staples the ticket once it is accepted. Export the notarized app.
3. **Or from Terminal**, after exporting a Developer ID–signed app to a folder named `export`:
   - Store your notary credentials once. The password is an app-specific password from account.apple.com.
     ```bash
     xcrun notarytool store-credentials papertack-notary --apple-id <your Apple ID> --team-id <your Team ID>
     ```
   - Zip the app:
     ```bash
     ditto -c -k --keepParent export/PaperTack.app PaperTack.zip
     ```
   - Submit it and wait for the answer:
     ```bash
     xcrun notarytool submit PaperTack.zip --keychain-profile papertack-notary --wait
     ```
   - If it says "Invalid", read the log it names:
     ```bash
     xcrun notarytool log <submission id> --keychain-profile papertack-notary
     ```
   - Staple the ticket to the app:
     ```bash
     xcrun stapler staple export/PaperTack.app
     ```
4. **Check it as Gatekeeper will.** It should say "accepted" and "source=Notarized Developer ID". Today's ad-hoc archive says "rejected", as expected.
   ```bash
   spctl --assess --type execute -vvv export/PaperTack.app
   ```
5. **The sandbox container.** A Developer ID build and the App Store build with the same bundle ID share one sandbox container, and so one library on that Mac.
