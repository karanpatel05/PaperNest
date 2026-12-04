# App Review notes (draft)

**Status:** draft, 2026-12-04. Written from the code at `41af0ea` for the release checklist's "App Review preparation" items; nothing here has been sent to Apple. **Owner:** everything marked `[OWNER: …]` is yours to fill in or decide before submitting. Section 1 is the text for App Store Connect; sections 2–5 back it up and answer the questions a reviewer is likely to ask.

**Where it goes.** App Store Connect → the app → the version → **App Review Information**:
- **Sign-in required:** No. PaperTack has no accounts.
- **Contact:** `[OWNER: name, phone, email for App Review]`.
- **Notes:** the text in section 1, which is under App Store Connect's 4,000-character limit.
- **Attachment:** `[OWNER: optional; see §3, "Something to try it on"]`.

There is one app record per platform, iOS (iPhone and iPad) and macOS (see `docs/APP_PRIVACY_ANSWERS.md`). Section 1 is written for both; drop the lines marked "iPhone and iPad only" from the Mac's notes.

---

## 1. Notes for the reviewer (paste into "Notes")

```text
PaperTack keeps documents and handwritten notes together: scan or import PDFs, pictures and other files, then read, mark up, sign and export them. Everything is stored on the device. There is no account and no sign-in.

FREE AND PRO
Free: scanning, importing, the library, reading, pen/highlighter/eraser, three notebooks, PDF/JPEG/PNG export (with a small "PaperTack" mark), backup.
Pro (auto-renewable, monthly or yearly, one-week free trial): unlimited notebooks, text recognition and search in scans, searchable PDF/text/Word export, password-protected PDFs, merge/split/extract pages, shapes and text markup, signatures, saving filled PDF forms, Compress, Redact, and export without the mark. Existing work is never locked or removed when a subscription ends.

THE PAYWALL
- Home > Profile (the person button at the top right) > Upgrade to Pro. Restore Purchases and Manage Subscription are there too.
- On first launch, after the welcome screens, if the account can take the free trial.
- Tapping any Pro feature opens it, naming that feature. Compress and Redact carry a "Pro" tag in Document Tools.
- Mac: the PaperTack Pro card at the bottom of Home.

TRYING PRO FEATURES (open a document; Document Tools is the toolbar button at the top right)
- Notebooks: Home > New Note, a fourth time.
- Text recognition: scan a page (Home > Scan), then Document Tools > Recognize Text; search finds the words.
- Searchable PDF, TXT, Word: the share button > PDF, TXT or Word.
- Password: share button > PDF > Password.
- Merge: library > Select > two documents > Merge Documents. Split: Document Tools > Edit Pages > Split.
- Shapes: toolbar > Shapes. Text markup: Document Tools > Annotate > Highlight Text.
- Signature, Fill Form, Compress, Redact: in Document Tools.
- No mark: share button > switch off "PaperTack mark".

PERMISSIONS (each asked only when the feature is first used)
Camera: scanning and photos in notes. Microphone: Record Audio (in a document's title menu). Face ID: the optional app lock in Settings. Photos (add only): saving pages to Photos. Local network: Wi-Fi Transfer. Tracking (iPhone and iPad only): see ADS.

ADS (iPhone and iPad only; none on the Mac, none for Pro)
Free users see a banner on Home and the lists, and sometimes a full-screen ad after an export (at most every five minutes). Never inside a document or the scanner. The tracking prompt appears with the first banner, after Google's consent form where required, never at launch. Without tracking, ads are non-personalised. Documents are never used for ads.

THINGS THAT MAY LOOK ODD
- The library starts empty. [OWNER: sample files, see attachment / link]
- Wi-Fi Transfer (Import > Wi-Fi Transfer): a computer on the same network opens the address shown (or scans the QR code) and types the six-digit code. It runs only while that screen is open.
- Web Browser: opens https pages privately (no cookies kept, no search engine) so a page can be saved as a PDF.
- Transcribing a recording happens on the device; the first time, the system may download its speech model.
- iCloud Sync is off until turned on in Settings > iCloud Sync, and uses the person's own iCloud. [OWNER: or "is not in this build"]
- Files sent with Open In or AirDrop land in the library's Inbox folder.
```

---

## 2. Free and Pro, in full

Source: `Sources/PaperTackUI/ProFeature.swift` (the one list; the paywall is built from it) and `docs/PRO_SUBSCRIPTIONS.md` (the boundary the owner approved on 2026-11-13).

**Free:** scan, import, the library and ZIP; crop, rotate and filters; reading (find, select and copy text, links, Go to Page, bookmarks, print, night mode); pen, highlighter and eraser; PDF, JPEG and PNG export with a small PaperTack mark; backup (Export All, automatic backup); three notebooks; iCloud sync.

**Pro** (`ProFeature`):

| Feature | How a reviewer tries it | Checked in |
|---|---|---|
| More than three notebooks | Home → New Note a fourth time | `SubscriptionStore.swift` |
| Text recognition (and the automatic background reading) | Scan a page, then Document Tools → Recognize Text; Home's search then finds its words | `DocumentModel`, `OCRPanel`, `AppEnvironment` |
| Searchable PDF, TXT and Word export | Share button → PDF (with the recognized words), TXT, or Word (Editable Text or Page Images); also Document Tools → Convert to Word | `ExportSheet.proFeature(for:)` |
| Password-protected PDFs (and reader limits) | Share button → PDF → Password, or switch off Allow Printing / Allow Copying | `ExportSheet.proFeature(for:)` |
| Merge, split, extract | Library → Select → choose documents → Merge Documents; Document Tools → Edit Pages → Split; Document Tools → Pages → choose pages → Extract Pages | `LibraryModel`, `DocumentModel`, `DocumentPagesSheet`, `DocumentToolsSheet` |
| Shapes, stamps, measuring and text markup | Toolbar → Shapes; Document Tools → Annotate → Symbol Stamp, or Highlight / Underline / Strikethrough Text | `DocumentModel`, `StampSheet`, `MeasureOverlay`, `TextSelectionOverlay` |
| Signatures (saving and placing) | Document Tools → Signature | `SignatureSheet`, `DocumentModel` |
| Saving a filled PDF form | Open a PDF with form fields → Document Tools → Process → Fill Form → save | `PDFFormSheet`, `FieldFillOverlay` |
| Compress | Document Tools → Process → Compress | `DocumentView` (`proMark(.compress)`), bulk export |
| Redact | Document Tools → Process → Redact, or Find & Redact | `DocumentModel.redact` |
| Export without the PaperTack mark | Share button → switch off "PaperTack mark" | `ExportSheet`, `ExportWatermarkSection`, `CompressSheet`, bulk export |

**When Pro ends:** nothing is removed or locked. Recognized text, annotations and documents stay, existing work stays viewable and exportable, and an operation already running finishes (`docs/PRO_SUBSCRIPTIONS.md`).

**The subscription:**
- monthly and yearly auto-renewable products in one group, each with a free one-week introductory offer;
- prices come from the App Store. `[OWNER: confirm the product IDs and prices; the owner's prices are US $0.99 a month and $7.99 a year]`;
- the paywall shows the renewal terms, Restore Purchases, Terms of Use, Privacy Policy and Support. `[OWNER: the three URLs in Subscriptions.plist must be live before review]`.
- **No sandbox tester note is needed:** there is no login, and App Review buys with its own sandbox account. `[OWNER: add one only if you want to point the reviewer at something specific]`

**Where the paywall can be reached:**
- Home → **Profile** (the person button at the top right of Home), then **Upgrade to Pro**;
- after the welcome screens on first launch, if StoreKit says the account can take the free trial (`RootView.presentFirstProOfferIfEligible`);
- any refused Pro feature opens it with "Included in PaperTack Pro: <feature>". Of the Pro tools, only Redact, Find & Redact and Compress carry a "Pro" tag (in Document Tools); the others say so when tapped;
- on the Mac, the PaperTack Pro card at the bottom of Home and the lists (`ProUpgradeCard`).

## 3. Something to try it on

**The library starts empty, and the app ships no sample documents.**
- **What a reviewer can do with no files:** make notebooks (Home → New Note), scan a printed page with the camera (iPhone and iPad), or save a web page as a PDF from the Web Browser.
- **Synthetic files that exercise the rest,** made by the tests with no real personal data (`Samples/README.md`):
  - `Samples/multilingual-letter.pdf`: three text pages in English, French and Spanish (export, Convert to Word, Find & Redact);
  - `Samples/password-protected.pdf`: the password prompt on import (password `sample`);
  - `Samples/receipt-portrait-exif6.jpg` and `Samples/whiteboard-300dpi.png`: pictures as pages;
  - `Tests/Fixtures/Interactive Form.pdf`: a PDF form with text fields and checkboxes, for Fill Form.

`[OWNER: choose one: attach these to App Review Information as a ZIP, or host them (for example on the support site) and put the link in section 1's "THINGS THAT MAY LOOK ODD". A hosted link can be opened in the app's own Web Browser, and downloaded files go to the library.]`

## 4. Permissions, and why

From `Apps/iOS/Info.plist` and `Apps/Mac/Info.plist`, `Apps/Mac/PaperTack.entitlements`, and the code that asks. Each is asked for only when the feature is first used, never at launch.

| Permission | Platform | Asked when | Purpose string (English) |
|---|---|---|---|
| Camera | iPhone, iPad | Scan, or a photo into a note | "PaperTack uses the camera to scan documents and add photos to notes. Captures are saved in your library on this device." |
| Microphone | all | Record Audio (a document's title menu) | "PaperTack uses the microphone when you choose Record Audio in a notebook or document. Recordings are saved in your library on this device." |
| Face ID | iPhone, iPad | Turning on the lock (Settings → Privacy → Require Face ID) | "PaperTack uses Face ID to unlock your library when you turn on the lock in Settings." |
| Photos, add only | iPhone, iPad | Export → Photos | "PaperTack adds the pages, pictures and videos you choose to save to Photos." Choosing photos to import uses the system picker, which needs no permission. |
| Local network | all | Opening Wi-Fi Transfer | "PaperTack uses the local network for Wi-Fi Transfer, so a computer on the same network can add files to your library and download from it while the transfer screen is open." |
| Tracking | iPhone, iPad | The first ad banner for a free user, after Google's consent form where required (`GoogleAds.swift`) | "PaperTack is free with ads. Allowing tracking lets Google show ads that are more relevant to you. Your documents are never used for ads." |

**What is not asked for:**
- **Speech recognition:** transcribing a recording uses on-device `SpeechAnalyzer` on a file, which needs no permission (measured on macOS 26; `Transcription.swift`). The first time a language is used, the system may download its speech model. The recording is never uploaded.
- Location, contacts, calendars, notifications: none.

**Background modes (iOS):**
- `audio`: a recording keeps playing with the screen locked;
- `remote-notification`: CloudKit's silent pushes for iCloud Sync.

**Mac sandbox entitlements:**
- user-selected files;
- printing;
- network client (the Web Browser, iCloud);
- network server (Wi-Fi Transfer);
- audio input (Record Audio).

Translations of the purpose strings are in `Apps/iOS/Resources/<lang>.lproj/InfoPlist.strings`.

## 5. What a reviewer may trip over

- **Ads** (iPhone and iPad, free users only; `docs/PRO_SUBSCRIPTIONS.md`, code at `df422ee`):
  - **Where:** Google Mobile Ads shows a banner above the bottom bar, or at the bottom of Home, Folders and the lists on iPad. After a successful export a full-screen ad may follow, at most once every five minutes. There are none in a document, the scanner or a sheet.
  - **Consent and tracking:** where Google requires it, its consent form comes first, then Apple's tracking prompt, once. **Every request is non-personalised unless tracking is allowed.** Profile → Ad Privacy Choices appears where Google requires it.
  - **Who sees them:** Pro has none, the Mac has no ad SDK, and a build without real product IDs or ad units shows none.
- **iCloud Sync:**
  - It is free, uses the person's private CloudKit database, and is off until they turn it on in Settings → iCloud Sync.
  - A build made without the iCloud container says "This build of PaperTack was made without iCloud, so sync is not available in it."
  - `[OWNER: say which the review build is. If sync is on, the reviewer's device must be signed in to iCloud to try it.]`
- **Wi-Fi Transfer** (Import → Wi-Fi Transfer, or the sidebar on iPad and Mac):
  - **How it works:** the device serves a page on the local network only while the transfer screen (or window) is open. A computer on the same network opens the address shown, or scans the QR code, and types the six-digit code shown (cryptographically random, `TransferAccess`).
  - **Safeguards:** five wrong codes from one address lock it out for 30 seconds ("Too many tries. Wait 30 seconds.").
  - **Plain http:** the screen says so ("transfers are not encrypted… Use a network you trust").
  - **The local network prompt** appears the first time the screen opens.
- **Web Browser** (sidebar, or Import → Web Page…):
  - **What it opens:** any https address, never http. There is no search engine, and nothing typed is sent to one.
  - **Private:** cookies and site data are not kept. History lists visited pages until cleared, and syncs when iCloud Sync is on. Bookmarks.
  - **What it is for:** **Save as PDF** puts the page in the library, and downloaded files land there too.
  - `[OWNER: the age-rating questionnaire asks about unrestricted web access. This browser opens any https address, so the answer is Yes unless it is restricted first. Check what the current questionnaire then gives as the rating.]`
- **Microphone and recordings:** Record Audio is in a document's or notebook's title menu, and the recording stays in the library on the device. Transcription happens on the device. Read Aloud uses the system voice and needs no permission.
- **Received files:** "Open in PaperTack", Copy to PaperTack, AirDrop and files put in PaperTack's folder in the Files app (or Finder over a cable) land in the library's **Inbox** folder. What cannot become pages is kept as the file it is.
- **The PaperTack mark on free exports** is intended (owner, 2026-11-15); Pro can switch it off. It is never put on the stored document or a backup.
- **App lock** (Settings → Privacy) hides the library behind Face ID, Touch ID or the device passcode. It does not encrypt; the footer says so.
- **Mac:** no ads; sandboxed (§4). The paywall is reached from Profile or the Pro card on Home.

## Before submitting `[OWNER]`

- Fill in the contact, and decide the sample files (§3), the sync state (§5) and the age-rating answer (§5).
- Make sure the review build has the real subscription product IDs and live Terms, Privacy and Support URLs (`Sources/PaperTackUI/Resources/Subscriptions.plist`). Without them the paywall offers no purchase, and no ads show (§2, §5).
- Keep section 1 in step with what the review build really does. If a Pro feature, a permission or the ads change, this file and section 1 change with them.
