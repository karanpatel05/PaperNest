# Device test scripts for the owner (draft)

**Status:** draft, 2026-12-04. Step-by-step checks on a real iPhone and iPad that the Simulator can't do. They cover the release checklist's device items (`docs/RELEASE_CHECKLIST.md`): camera scanning, Apple Pencil, two-device sync, storage-full and interrupted-import recovery, purchases, and the ads in a TestFlight build. None of these has been run yet.

Each script lists what must be in place first, the steps, what you should see, and what to write down.

## Before any script

- **Use a library you can lose.** A development build keeps its library in its own app container, and deleting the app deletes the library. Before the risky scripts (4, 5 and 6), choose Settings → **Export All Documents…** and keep the ZIP off the device. Use only synthetic test documents, such as the files in `Samples/` (print one for the camera script), never real paperwork.
- **Use sandbox and test accounts.** Never enter real payment details. For sync, use an Apple Account and devices you're happy to sign in and out of iCloud on.
- **Live ads.** Read script 6's warning before any run that could show ads. Short version: **never tap an ad in PaperTack unless it is labelled "Test mode".**

### Where to record results

Add one entry at the top of `docs/TEST_MATRIX.md` for each session, in the same style as the entries already there. Never mark a step you didn't run as passed.

```markdown
## 2026-MM-DD — Device check: <script name> (owner)

Device: <model>, iOS/iPadOS <version>. Build: <commit from `git rev-parse --short HEAD`>, <Debug from Xcode | TestFlight build number>.

| Step | Result |
|---|---|
| 1. … | **Passed.** What you saw. |
| 2. … | **Failed.** What happened, and a screenshot name if you took one. |

**Not run:** the steps you skipped, and why.
```

Then tick the matching item in `docs/RELEASE_CHECKLIST.md` only when every step of it has passed on the device.

---

## Script 0 — Install a development build from Xcode

**Needed first:**
- Xcode on this Mac, with the license accepted (`docs/APPLE_SETUP.md` §0).
- `Config/Signing.local.xcconfig` exists. It is git-ignored and already holds your own signing values: `PAPERTACK_BUNDLE_ID` and `PAPERTACK_TEAM_ID`, and possibly the iCloud lines and the AdMob IDs. **Never paste its values** into a document, a message or a commit.
- After any change to that file or to `project.yml`, run `xcodegen generate` in the repository folder.

**Steps:**
1. Connect the iPhone or iPad by cable and unlock it. Tap **Trust** on "Trust This Computer" and enter the passcode.
2. In Xcode, open `PaperTack.xcodeproj`. Choose the **PaperTack-iOS** scheme, then choose the device in the run-destination menu.
   - If the device isn't listed, choose **Manage Devices…** (Device Hub in current Xcode), select the device and click **Pair** ([Apple: Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)).
3. If Xcode asks for **Developer Mode**, turn it on: on the device, Settings → Privacy & Security → Developer Mode → on → Restart. After the restart, tap **Enable** and enter the passcode ([Apple: Enabling Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)). The switch appears only once the device has been paired.
4. **Arguments for routine runs:** none are needed for ads. Since 2026-12-04 a debug build always uses Google's test ad units, even with your real AdMob IDs in `Signing.local.xcconfig`. It asks for your live units only when launched with `-PaperTackDebugLiveAds YES`, so **never add that argument**. `-PaperTackDebugAds YES` still works: it asks for test ads even in a build without your IDs.
5. Press **Run** (⌘R).

**Expected:**
- The build finishes with no warnings.
- PaperTack opens on the device and Home appears.
- With `Subscriptions.plist` still empty, every feature is unlocked, no Pro offer can be bought, and no ads appear. That is the normal state before release.

**Record:**
- device model and OS version;
- Xcode version;
- commit;
- warnings, if any;
- whether Developer Mode or pairing was needed.

---

## Script 1 — Camera scanning (iPhone, then iPad)

**Needed first:** Script 0. A printed synthetic page, for example a sample from `Samples/`, on a table in ordinary room light.

**Steps:**
1. Start a scan. When asked, read the camera prompt, then tap **Allow**.
   *Expected:* the prompt says PaperTack uses the camera to scan documents and add photos to notes, and that captures are saved in your library on this device.
2. Choose **Auto** and hold the device still over the page.
   *Expected:* the page edges are outlined and the shutter fires by itself once the outline holds still.
3. Switch to **Manual** and capture a second page with the shutter button. Capture a third page.
4. On the review screen, try **Move earlier** and **Move later**, the presets (**Original**, **Auto**, **Enhanced**, **High Contrast**) and **Remove shadows**. Then **Keep Scan** and save.
   *Expected:* a document with 3 pages in the order you chose; the pages are sharp and the edges correct.
5. Try the other modes once each: **Photo**, **Whiteboard**, **ID / Card**, **Flash** on and off, and the **System scanner**.
6. Open the document and crop and rotate one page. Then reset the crop.
   *Expected:* the full original page comes back, because originals are never modified.
7. Run **Recognize Text** on the document, then search for a word printed on the page.
   *Expected:* the search finds it.
8. Turn camera access off in the device's Settings → PaperTack → Camera, then start a scan.
   *Expected:* "Camera unavailable. Allow camera access in Settings, or import photos." with **Retry**. Turn access back on.
9. On the iPad, repeat steps 2–4 in portrait and in landscape.

**Record:**
- each step's result;
- whether Auto fired by itself;
- any blurred or badly cropped page;
- how long recognition took for 3 pages;
- device and orientation.

Checklist item: "passes real-device camera scanning".

---

## Script 2 — Apple Pencil (iPad)

**Needed first:** Script 0 on an iPad with an Apple Pencil. Note the iPad model and the Pencil model.

**Steps:**
1. Make a new notebook and write a line with the **pen** using the Pencil.
   *Expected:* the ink follows the tip with no visible gap or lag, including when you write fast.
2. Rest your palm on the screen while writing.
   *Expected:* no stray marks from the palm.
3. With **Draw with Finger** off, drag a finger on the page.
   *Expected:* the page scrolls and nothing is drawn. Turn **Draw with Finger** on, and the finger draws. Turn it off again.
4. In the pen's tool settings, turn **Pressure Sensitivity** on, then off.
   *Expected:* with it on, pressing harder draws a wider line; with it off, the width stays the same.
5. Use the highlighter, then the eraser, then the lasso. Draw around some writing and drag it somewhere else.
   *Expected:* each tool does what it says, and the moved writing stays where you dropped it.
6. Set a double-tap (or squeeze, on Apple Pencil Pro) action in the iPad's Settings → Apple Pencil, then double-tap (or squeeze) in the notebook.
   *Expected:* the tool changes as set. A double-tap while a sheet is open over the notebook changes nothing underneath.
7. Switch to **Select** mode and drag with the Pencil.
   *Expected:* the page scrolls and nothing is written (owner's decision, 2026-11-30).
8. Zoom in and write, then undo and redo.
9. Lasso some handwriting and choose **Convert to Text**.
   *Expected:* the words are read on the device and shown for checking before they are inserted.
10. Close and reopen the notebook, then export it as PDF and open the PDF in Files.
    *Expected:* the ink is exactly where it was, in the app and in the PDF.
11. Turn on **Read Only** for the notebook and try to write.
    *Expected:* nothing is drawn, and double-tap and squeeze do nothing.

**Record:**
- each step's result;
- any offset between the Pencil tip and the ink (estimate in millimetres);
- iPad and Pencil models.

Checklist item: "M3 notebooks verified, including Apple Pencil on hardware".

---

## Script 3 — Sync between two devices

**Needed first:**
- **The real iCloud container.** Until it exists, every build says sync is not available. Follow `docs/APPLE_SETUP.md` §2:
  1. Create the iCloud container for the real bundle ID.
  2. On the App ID, enable iCloud (CloudKit, with that container) and Push Notifications.
  3. Add the three iCloud lines to `Config/Signing.local.xcconfig`, run `xcodegen generate`, and rebuild.
- **For a build run from Xcode**, the Development environment creates its record types the first time each kind of thing is saved; step 2 below does that.
- **For a TestFlight build**, the schema must first be deployed to **Production** in CloudKit Console. That deploy is your step to approve (`docs/APPLE_SETUP.md`, "Production").
- **Two devices** (or a device and a Mac) signed in to the same Apple Account, each running a build made with those lines.

**Steps:**
1. On both devices, open Settings → **iCloud Sync** and turn on **Sync with iCloud**.
   *Expected:* the status reads Available, then Up to date.
2. On device A, make one of everything:
   - a folder;
   - a notebook with a stroke;
   - an imported PDF;
   - a file that isn't a PDF;
   - a saved signature;
   - a recording in a notebook;
   - a bookmark, and a page opened in the web browser.

   *Expected:* within a minute or so, each appears on device B. The system decides part of the timing, so note how long each one takes.
3. On device B, rename the PDF and add ink to it.
   *Expected:* both changes appear on device A.
4. **Offline edit:**
   1. Turn on Airplane Mode on device A and change a page there.
   2. On device B, change the same page differently.
   3. Turn Airplane Mode off on device A.

   *Expected:* no change is lost. The status shows **Review changes**, and both versions can be found.
5. Delete a document on device A.
   *Expected:* it moves to Recently Deleted on device B. Restore it on device B, and it comes back on both.
6. **Optional, only on a test device:** sign out of iCloud on device B.
   *Expected:* the status reads "Not signed in". Every document stays on device B. Sign back in.
7. On device A, choose **Delete iCloud Data…** and confirm.
   *Expected:* sync turns off on device A and device B stops syncing when it notices. No document is deleted on either device.
8. **Optional:** in CloudKit Console (Development), look at one of your own records.
   *Expected:* the fields `name`, `payload`, `strokes`, `fileName`, `assetName`, `link`, `docTitle`, `docAuthor`, `docSubject`, `docKeywords`, `pageURL` and `pageTitle` are encrypted.

**Record:**
- each step's result;
- time to appear;
- what the conflict looked like;
- both devices' models and OS versions;
- Development or Production.

Checklist item: "M2 sync verified on two devices: create, rename, offline edit, conflict copy, delete/restore, account sign-out".

---

## Script 4 — Full disk and an interrupted import (safe and reversible)

Apple publishes no guidance on filling a device's storage for testing. These steps fill storage only with files you can delete, and they undo every change at the end.

**Needed first:**
- Script 0.
- **Export All Documents** done, with the ZIP kept off the device.
- A device with no data on it you'd mind losing.
- Write down the device's free space (Settings → General → iPhone/iPad Storage).
- **Turn off Settings → App Store → Offload Unused Apps.** When storage runs low, iOS may otherwise remove apps on its own. Write down the setting so you can put it back.

**Part A — interrupted imports (no disk filling):**
1. Open Import → **Wi-Fi Transfer…** and connect from the Mac's browser (script 6 isn't needed for this). Start uploading a large file, about 1 GB; on the Mac `mkfile 1g ~/Desktop/papertack-big-test.bin` makes one. Close the transfer screen on the device halfway through.
   *Expected:*
   - the browser shows the transfer has ended;
   - nothing half-made appears in the Inbox;
   - PaperTack keeps working.
2. Import a large multi-page PDF from Files, and **force-quit** PaperTack (swipe it away in the app switcher) while it shows "Importing…". Reopen PaperTack.
   *Expected:*
   - the library opens with no error;
   - the PDF is either complete or not there, never there with missing pages.
3. Scan 5 pages and force-quit while saving. Reopen PaperTack.
   *Expected:* the same as step 2.
4. Compare PaperTack's size in Settings → General → iPhone/iPad Storage with the size before.
   *Expected:* no lasting growth from the interrupted imports. The app clears leftover files when it next opens.

**Part B — nearly full storage:**
1. Fill the device with throwaway files until about 1–2 GB is free. For example, on the Mac make a few large files (`mkfile 5g ~/Desktop/filler-1.bin`), AirDrop them to the device and choose **Save to Files → On My iPhone/iPad**. Don't put them in PaperTack's folder, which would import them.
2. In PaperTack:
   1. scan 5 pages;
   2. import a large PDF;
   3. over Wi-Fi Transfer, upload a file larger than half the remaining free space;
   4. choose Export All Documents.

   *Expected:*
   - No crash.
   - Anything that doesn't fit is refused with a clear message. The Wi-Fi upload shows "Couldn't add", because the transfer refuses any upload it hasn't twice the room for.
   - Nothing is left half-saved, and every earlier document still opens.
3. **Optional, low memory:** with storage still low, open a long document, switch to the Camera and two or three other large apps, then come back.
   *Expected:* PaperTack returns to the same document, or reopens cleanly.
4. **Undo everything:**
   1. Delete the filler files.
   2. Empty **Recently Deleted** in the Files app.
   3. Check that free space is back to what you wrote down.
   4. Set **Offload Unused Apps** back.
   5. Delete `~/Desktop/papertack-big-test.bin` and the filler files on the Mac.

**Record:**
- free space before, during and after;
- each step's result and any message shown;
- whether any document was damaged. If one was, stop and keep the device as it is for the engineers.

Checklist item: "Storage-full, low-memory and interrupted-import recovery tested on device".

---

## Script 5 — Sandbox purchase and restore

**Needed first:**
1. **In App Store Connect** ([Apple: sandbox testing](https://developer.apple.com/documentation/storekit/testing-in-app-purchases-with-sandbox)):
   - the Paid Applications Agreement signed;
   - one subscription group with the monthly (US $0.99) and yearly (US $7.99) products;
   - a sandbox tester under Users and Access → Sandbox → (+), using an email address never used for an Apple Account ([create a sandbox account](https://developer.apple.com/help/app-store-connect/test-in-app-purchases/create-a-sandbox-apple-account/)).

   Product changes can take up to an hour to reach the sandbox.
2. **A way for the build to offer Pro.** Either:
   - **(a) The release way.** Put the two real product IDs and published `https://` privacy and terms addresses in `Sources/PaperTackUI/Resources/Subscriptions.plist`. This waits on hosting the site (see the release docs report).
   - **(b) Debug only, before the site exists.** Keep the **PaperTack-iOS** scheme, which has no local StoreKit file, and add `-PaperTackDebugProProducts <monthly ID>,<yearly ID>` with your real IDs to its Run arguments. This should load the real products from the sandbox; **it hasn't been tried yet**, so record what happens.
   - Don't use the `PaperTack-Subscriptions` scheme on a device. It runs against local test products and a `/tmp` library meant for the Simulator.
3. **Ads in this debug build are Google's test ads** (script 0). As soon as Pro can be bought, a free user sees ads, labelled "Test mode". A debug build requests your live ads only with `-PaperTackDebugLiveAds YES`, so **don't add it**.

**Steps:**
1. Launch PaperTack and open Profile, then the Pro offer.
   *Expected:* both plans, with prices from the App Store, not typed into the app. A free trial appears only if you set one up in App Store Connect.
2. Choose the yearly plan.
   *Expected:* Apple's purchase sheet shows **[Environment: Sandbox]**. If it doesn't, stop: you're not in the sandbox.
   - Sign in with the sandbox tester when asked. After the first attempt, the device's Settings → Developer shows a Sandbox Apple Account entry.
   - Confirm the purchase.
3. *Expected after buying:*
   - Profile shows Pro;
   - a Pro tool, such as Recognize Text, works;
   - the test ad banner disappears.
4. Choose Profile → **Manage Subscription**.
   *Expected:* Apple's subscription screen opens.
5. **Renewal and expiry.** In the sandbox, a yearly subscription renews about every hour and a monthly one every 5 minutes, up to 12 times ([sandbox account settings](https://developer.apple.com/help/app-store-connect/test-in-app-purchases/manage-sandbox-apple-account-settings/)).
   - Cancel in Settings → Developer → Sandbox Apple Account → Manage, or in Manage Subscription, and wait for the period to end.
   - *Expected:* PaperTack goes back to Free; the documents are untouched; notebooks beyond three still open; the test banner returns.
6. **Restore.** Delete and reinstall the app, or use a second device signed in to the same sandbox tester. Choose Profile → **Restore Purchases**.
   *Expected:* Pro comes back while the subscription is active.
7. **Optional:** in the sandbox settings, try **Ask to Buy** and an interrupted purchase. Use **Clear Purchase History** to be offered the introductory offer again; afterwards, sign out of the sandbox account and back in.
8. **On the Mac:** run the Mac app from Xcode and buy once.
   - Sign in to the sandbox under App Store → Settings when asked.
   - *Expected:* Pro unlocks; the Pro card at the bottom of Home and the lists disappears.

**TestFlight builds** always use the sandbox and are never charged. There, subscriptions renew daily, up to 6 times a week ([Apple: TestFlight subscriptions](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testing-subscriptions-and-in-app-purchases-in-testflight)).

**Record:**
- way (a) or (b);
- storefront;
- each step's result;
- the time Pro took to unlock and to end.

Checklist item: "M5 subscriptions: purchase, restore, renewal, expiry, refund/revocation, grace period". Refunds and billing grace need App Store Connect's sandbox tools; record them separately if you test them.

---

## Script 6 — Ads in a TestFlight build: real ads for a free user only, none for Pro

> **⚠ Never tap your own live ads.** Google forbids testing your ads by clicking them, and counts publishers clicking their own live ads as invalid traffic. Doing it can get your AdMob account limited or closed ([AdMob: invalid activity](https://support.google.com/admob/answer/3342054); [AdMob: test your ads](https://support.google.com/admob/answer/2753860)). Don't ask friends or testers to tap them either. In this script, tap an ad only if it shows a **"Test mode"** label, which Google says is safe to click. If you see an ad without that label, **look but don't touch**.

**Step 0 — before anything else, register each test device in AdMob** ([AdMob: add a test device](https://support.google.com/admob/answer/9691433)):
1. Allow tracking for PaperTack on the device. AdMob recognises a test device by its advertising identifier (IDFA), and Google's SDK sends it only when tracking is allowed ([Google: IDFA](https://developers.google.com/admob/ios/privacy/idfa)). Also check that Settings → Privacy & Security → Tracking → **Allow Apps to Request to Track** is on before the first launch.
2. Find the device's IDFA. Apple's Settings don't show it, as Google notes. PaperTack doesn't show it either. You need an IDFA viewer app you trust. (A *debug* build doesn't need any of this: it shows only test ads, and "Ads in a debug build on your device" below registers the device for the consent form.)
3. In AdMob: Settings → **Test devices** → **Add test device**. Give it a name, choose iOS, enter the IDFA, choose an Ad Inspector gesture (Shake, or Flick twice), and Save.
4. Wait. Google says registration can take up to an hour, sometimes 24 hours.

**Needed first for a TestFlight build to request real ads:**
- Your AdMob app ID and the banner and interstitial unit IDs in the archive's build settings. They are already in `Signing.local.xcconfig`.
- `Subscriptions.plist` with the real product IDs and `https://` privacy and terms addresses. Without them nobody sees ads, because nobody could buy Pro.
- The products in App Store Connect.
- Ads serve only partly until the App Store listing is linked in AdMob and `app-ads.txt` is published on the developer website ([AdMob: app-ads.txt](https://support.google.com/admob/answer/9363762)).
- The GDPR message published under AdMob → Privacy & messaging, for users in Europe.

**Steps, as a free user** (fresh install; a sandbox account without an active subscription):
1. Open PaperTack and go to Home.
   *Expected:*
   - In the US and Canada, normally no consent form appears.
   - Apple's tracking prompt appears once, with nothing else on screen and never at launch. It reads: "PaperTack is free with ads. Allowing tracking lets Google show ads that are more relevant to you. Your documents are never used for ads." Choose **Allow** on a test device (see step 0).
   - Since 2026-12-04, ads are personalised only when tracking is allowed. After **Ask App Not to Track**, or with tracking off in Settings, every ad is requested as non-personalised (Google's Publisher Privacy Treatment set to off, plus `npa=1`). The ads still appear and look the same. To check, turn PaperTack's tracking off in Settings → Privacy & Security → Tracking: the banner must keep showing.
2. Look at the bottom of Home, Folders and the library's lists.
   *Expected:* a banner with a **Test mode** label. If there's no label, don't tap; wait for registration and try later.
3. Open a document, the scanner and a sheet.
   *Expected:* no banner in any of them.
4. Export a document (share it, or save it to Files) and let the sheet close.
   *Expected:* a full-screen ad appears, if one has loaded. Export again within 5 minutes and no full-screen ad appears. After 5 minutes, the next export shows one again.
5. Open Profile.
   *Expected:* **Ad Privacy Choices** appears only where Google requires it, probably not in the US or Canada. Record whether it shows.
6. **Optional:** make the Ad Inspector gesture you chose in step 0.
   *Expected:* Google's Ad Inspector opens. It opens only on test devices.

**Then as Pro:**

7. Buy Pro with the sandbox tester (script 5).
   *Expected:* the banner goes; exports show no full-screen ad.
8. Delete the app, reinstall it from TestFlight, open it and Restore Purchases.
   *Expected:* no tracking prompt, no consent form and no ads at any point, because the SDK never starts for a Pro user.
9. Let Pro expire, or cancel and wait.
   *Expected:* ads return.

**Mac TestFlight build:**

10. *Expected:*
    - no ads, ever;
    - a free user sees a PaperTack Pro card at the bottom of Home and the lists;
    - with Pro, the card is gone;
    - no tracking prompt.

**Ads in a debug build on your device** (Google's consent form as in Europe; test ads only):
1. Run a debug build on the device with Pro purchasable (script 5, step 2). Add `-PaperTackDebugAdsResetConsent YES` to the Run arguments.
2. Open Home and watch Xcode's console. The first time the consent form and the ads load, Google's SDKs print this device's ID in a line that mentions `testDeviceIdentifiers`. Copy every ID they print.
3. Add `-PaperTackDebugAdsTestDevices <ID>` to the Run arguments, with several IDs separated by commas, and `-PaperTackDebugAdsGeography EEA`. Run again.
   *Expected:* Google's consent form appears as it would in Europe, and the banner shows a test ad ("Test mode"). Profile shows **Ad Privacy Choices**, and it reopens the form.
4. Remove `-PaperTackDebugAdsGeography` and `-PaperTackDebugAdsResetConsent` when done.

The Simulator counts as a test device already, so there steps 1 and 3 are enough without an ID (`docs/PRO_SUBSCRIPTIONS.md`).
- Apple's tracking prompt appears only once per install. To see it again, delete and reinstall the app.

**Record:**
- the date each device was registered;
- whether the Test mode label appeared;
- each step's result;
- any ad seen inside a document, the scanner or a sheet. That would be a bug: take a screenshot, but don't tap the ad.

Checklist item: "Check a TestFlight build shows real ads only to a free user, and none to Pro".

---

## Extra checks while you have the device

These aren't on the checklist yet, but are worth a line in the same entry:

- **Transcription on iPhone (iOS 26 or later).** Transcribe a short audio file.
  - The code asks for no speech permission. That was measured only on macOS.
  - *Expected:* no permission prompt, no crash, and the words are recognised. The first time, a language model may download.
- **Microphone:** the first Record Audio shows the microphone prompt; recording and playback work, also with the screen locked.
- **Face ID:** turning on the app lock shows the Face ID prompt; the lock hides the library when you come back.
- **Save to Photos:** the first save asks only to add photos.
- **Local network:** the first Wi-Fi Transfer asks for local network access; a computer on the same Wi-Fi can connect with the code.
