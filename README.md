# PaperTack

<p align="center">
  <img src="docs/images/readme/mac-document.png" alt="PaperTack on Mac: a lecture PDF open with page thumbnails and the Document Tools panel" width="720">
</p>

<p align="center">
  A native document scanner, notebook and PDF workspace for iPhone, iPad and Mac.
</p>

<p align="center">
  Scan paper on iPhone, organize and annotate on iPad, then edit and export wherever you work.
</p>

PaperTack is designed around a simple promise: your documents should feel as easy to work with as a notebook, without giving up the power of a serious PDF tool. It is built with SwiftUI and Apple frameworks, with shared document logic across iOS, iPadOS and macOS. The interface is localized in English, French and Spanish.

"PaperTack" is a placeholder working name, not a cleared trademark. Branding lives in `Sources/PaperTackCore/Brand.swift` and `Config/Base.xcconfig`.

**Status:** active development. Scanning, import, the library, notebooks, markup, text recognition, media, the web browser and export are implemented and covered by unit and Simulator UI tests. What needs real hardware or Apple services has not been tested yet: the camera, the Face ID and Touch ID prompts, iCloud sync and App Store purchases. The app is not production-ready; see [docs/REFERENCE_FEATURE_INVENTORY.md](docs/REFERENCE_FEATURE_INVENTORY.md) for each feature's status, and [docs/IMPLEMENTATION_PLAN.md](docs/IMPLEMENTATION_PLAN.md) and [docs/TEST_MATRIX.md](docs/TEST_MATRIX.md) for the scope and evidence.

## Screenshots

The design is calm and native: familiar Apple navigation, generous spacing, focused tool panels and a workspace that adapts between phone, tablet and Mac. These are screenshots of the current build, taken with a library of made-up sample documents.

<p align="center">
  <img src="docs/images/readme/iphone-home.png" alt="PaperTack Home on iPhone with recent documents, folders and the Browser tab" width="30%">
  <img src="docs/images/readme/iphone-document.png" alt="A recipe PDF open in the PaperTack editor on iPhone" width="30%">
  <img src="docs/images/readme/iphone-export.png" alt="The Export sheet on iPhone with PDF, JPEG, PNG, HEIC, TXT and Word formats" width="30%">
</p>

<p align="center">
  <img src="docs/images/readme/ipad-library.png" alt="All Documents on iPad in grid view, with folders and page thumbnails" width="48%">
  <img src="docs/images/readme/ipad-document.png" alt="A PDF open on iPad with the Document Tools panel" width="48%">
</p>

<p align="center">
  <img src="docs/images/readme/mac-home.png" alt="PaperTack Home on Mac, with Web Browser and Wi-Fi Transfer in the sidebar" width="720">
</p>

## What PaperTack can do

- **Scan:** a camera scanner with Document, Book, Whiteboard and ID / Card modes. After each capture it says when a page looks blurry, steep or too dark, has glare, or repeats an earlier page. An open book captured once becomes its two pages.
- **Import from anywhere:** PDFs, pictures (HEIC and WebP included) and videos from Files and Photos. Text, RTF and Word files become editable pages, and so do Excel files on iPhone and iPad. Files sent from other apps, AirDrop or Finder land in an Inbox folder, and Wi-Fi Transfer moves files to and from another device's browser on the same network: scan its QR code, or type the address and code it shows.
- **Organize:** folders, favorites, recents, color labels and Recently Deleted. Select several documents to merge, duplicate, move or delete them, split a document or extract pages, and create or extract ZIP archives. Any other kind of file is kept byte for byte, with a picture of its contents in the library where the system can make one.
- **Search:** titles, recognized text, typed text, handwriting and what was said in recordings. Results name the page and show the words around the match.
- **Notebooks:** 18 paper types, from lined, grid, dotted and Cornell to planners, a monthly calendar, music staff and storyboards, and any page can be saved as a template. Pen, highlighter, eraser and lasso, a zoom window for small writing, handwriting turned into text, and Apple Pencil double-tap and squeeze. Record audio while you write, then play it back with the ink appearing as it was written.
- **Mark up:** highlight, underline or strike through exact words; add shapes (outlined or filled), text boxes, callouts, pictures and stamps (Approved, Paid, Draft, your own words, symbols); place stickers, including your own cut from a lasso selection; pin comments with replies to a spot on the page; link marks to a page or a web address; hide what to remember under study tape; and measure distances and areas. Lasso any of it to move, resize, rotate, recolor, copy or delete it.
- **Fill and sign:** fill a PDF's own form fields (text, checkboxes, radio buttons, dropdowns and dates), or find the blanks on a flat PDF and fill those. Place saved signatures and initials with the date and a printed name, and check the digital signatures a PDF already carries.
- **Edit PDFs:** crop, rotate, reorder, replace and delete pages. Retype a PDF's own text in place, and move or remove its pictures. Find & Redact removes words, email addresses, phone numbers, dates, card numbers and Social Security numbers across pages. Compare two documents side by side or overlaid, remove blank and repeated pages, show or hide PDF layers, open files attached inside a PDF, and edit a document's title, author, subject and keywords.
- **Read and present:** bookmarks, the PDF's own contents, Night Mode, two pages side by side, Reading View, Read Aloud, and find with Match Case and Whole Words. A document reopens at the page last read. Present full screen a page at a time with a laser pointer, a pen pointer and private speaker notes.
- **Recognize text:** on-device OCR in English, French and Spanish, with corrections that search and exports pick up. Read the details of a receipt, business card or invoice, and review them before saving.
- **Play media:** audio and video with speed control, audiobooks, playlists, background audio with Now Playing controls, and picture in picture. Make timestamped transcripts on the device, extract the audio from a video, or convert audio to M4A.
- **Browse the web:** a private browser with tabs and history that saves pages as PDFs and downloads files into the library.
- **Export and share:** PDF, archival PDF (PDF/A-2b), JPEG, PNG, HEIC, plain text, Word and ZIP, with page ranges, page numbers, headers and footers, watermarks, a password, and print or copy limits. The export shows its size before it is made. Compress documents and ZIP archives, and save pages to Photos.
- **Keep it safe:** an app lock with Face ID, Touch ID or the device passcode on iPhone, iPad and Mac, and automatic daily or weekly backups to a folder you choose. Originals are never modified.
- **Waiting on Apple accounts:** iCloud sync (documents, files and recordings) and the Pro subscription (StoreKit 2, with a free tier that shows ads and marks its exports) are built. They stay off until an Apple team, an iCloud container and App Store products are set up.

Still planned: Dropbox and Google Drive, files that stay in the cloud until opened, RAR archives, MP3 output, removing objects from photos, and a VPN.

## Feature tour

| Area | Included today |
|---|---|
| Capture | Camera scanner with Document, Book, Whiteboard and ID / Card modes, advice after each capture, import from Files and Photos, Inbox, Wi-Fi Transfer |
| Library | Folders, favorites, recents, color labels, any file type, merge, split, extract pages, ZIP, full-text search |
| Notebooks | 18 paper types, templates, pen, highlighter, eraser, lasso, zoom window, handwriting to text, audio recordings |
| Markup | Text highlight/underline/strike, filled shapes, text boxes, callouts, stamps, stickers, comments, links, tape, measure |
| PDF tools | Forms, signatures, edit text and pictures, Find & Redact, compare, layers, attachments, document properties |
| Reading | Bookmarks, contents, Night Mode, two pages, Reading View, Read Aloud, presentation mode |
| Media | Audio and video player, playlists, picture in picture, on-device transcripts, audio extraction |
| Web | Private browser with tabs, history, downloads and save as PDF |
| Output | PDF, PDF/A, JPEG, PNG, HEIC, TXT, Word, ZIP; watermarks, passwords, compression, Save to Photos |
| Platforms | Native SwiftUI apps for iPhone, iPad and Mac; English, French and Spanish |

## Finding your way around

- **Library:** in All Documents or a folder, **Select** chooses several documents, and **More** offers merge, duplicate, color label, move and delete. A document's **⋯** menu has **Duplicate**, **Extract Pages** and **Color Label**. The source documents stay unchanged, and the new ones are editable.
- **Files:** anything that is not a page-based document keeps its original bytes and name. It opens in the system's Quick Look viewer, or in PaperTack's player for audio and video; **Info** shows its details, Share and Save a Copy.
- **Documents:** the toolbar over the page holds Select, the pen, highlighter, eraser and lasso, the insert tools and Undo. The button at the top right (⌥⌘0 on the Mac) shows **Document Tools**: Pages, Edit PDF, Annotate, Insert, and Process (forms, compression, redaction, comparison and more), with **Export / Save** at the bottom. Tap the document's name for **Properties…**, **Record Audio** and **Recordings…**.
- **Notebooks:** **New Note** on Home or in Documents makes one. Pick its paper from the Paper, Planning and Creative groups; the same picker adds pages later.
- **Wi-Fi Transfer and the web browser:** rows in the sidebar on iPad and Mac. On iPhone the browser is a tab of its own and Wi-Fi Transfer is at the end of Home.
- **Settings:** the app lock (Privacy), Automatic Backup, Apple Pencil double-tap, and iCloud sync.

## Why it is built this way

- Originals are immutable; edits are stored as page transforms and history.
- SQLite is the single authority for metadata, while assets are durable, content-addressed files.
- Page geometry is shared across rendering, ink, text and OCR so coordinates stay consistent.
- The shared code uses only Apple frameworks and the system SQLite. The one third-party package is Google's Mobile Ads SDK, in the iPhone and iPad app only, for the free tier's ads.

## Layout

| Path | What |
|---|---|
| `Package.swift` | Swift package with all shared code, tests, a dev Mac executable, the library seeder and the sample generator |
| `Sources/PaperTackCore` | Domain model, page geometry, sort keys, branding |
| `Sources/PaperTackStore` | SQLite metadata store, content-addressed asset files, migrations, recovery |
| `Sources/PaperTackImport` | Import and validation for PDFs, pictures, text and files, password-protected PDFs, ZIP extraction, PDF notes and attachments, media inspection and transcripts |
| `Sources/PaperTackRender` | Page rendering (vector PDF, upright images, filters) |
| `Sources/PaperTackExport` | PDF, PDF/A, image, text, Word and ZIP export, watermarks, compression, backups |
| `Sources/PaperTackSync` | iCloud sync through CKSyncEngine: records and original files |
| `Sources/PaperTackUI` | Shared SwiftUI views, view models, localization (en/fr/es) |
| `Apps/Mac` | Native macOS app entry point, Info.plist, entitlements |
| `Apps/iOS` | iPhone/iPad app entry point, Info.plist, UI tests |
| `Apps/Shared` | Asset catalog and privacy manifest shared by both apps |
| `Tools/` | Sources of `papertack-seed` (library seeder) and `papertack-samples` (sample generator) |
| `project.yml` | XcodeGen spec for the iOS and macOS app targets |
| `Tests/` | Swift Testing suites and synthetic fixtures (`Tests/Support`) |
| `Samples/` | Synthetic sample documents (regenerate with `swift run papertack-samples Samples`) |
| `website/` | Landing page proposal |
| `docs/` | Spec, architecture, plan, feature inventory, test matrix, Apple setup, release checklist, handoff |

## Requirements

- macOS 14 or later to run the Mac app. Development so far used macOS 26.6.2 on Apple silicon.
- Swift 6 toolchain. Command Line Tools 26.2 (Swift 6.2.3) is enough for the package, its tests and the dev Mac app.
- Full Xcode for the iOS/iPadOS app, simulators, sanitizers, StoreKit testing, archives and String Catalog tooling. Verified with Xcode 27.1.
- Deployment targets are iOS/iPadOS 17.0 and macOS 14.0, set by `CKSyncEngine` and the Observation framework. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#platform-and-deployment-targets).

The Swift package has no third-party dependencies: it uses Apple frameworks and the system SQLite. The iPhone and iPad app adds Google's Mobile Ads SDK through `project.yml`; the Mac app and `swift test` never depend on it.

## Build and test

The scripts keep build output in `~/Library/Caches/PaperTack/build-<hash>`, not in the checkout (`scripts/env.sh`). This checkout lives on an iCloud-synced Desktop, where iCloud adds attributes that make `codesign` fail and syncs hundreds of MB of build output. For ad-hoc SwiftPM commands use `scripts/swift.sh <command> …`, for example `scripts/swift.sh build`.

```bash
./scripts/test.sh
```

This runs every test suite. Add `--sanitize=thread` or `--sanitize=address` for sanitizer runs (Xcode only). With only Command Line Tools selected, the script adds the framework search paths that Swift Testing needs (see the comments inside it). If Xcode is installed but its license isn't accepted yet, prefix commands with `DEVELOPER_DIR=/Library/Developer/CommandLineTools`.

```bash
./scripts/build-mac-app.sh
```

This builds an ad-hoc-signed development `PaperTack.app` and prints its path under `~/Library/Caches/PaperTack/`. Add `release` for an optimized build or `--sandbox` to sign with the App Sandbox entitlements. To run it, `run-mac-app.sh` builds the app, seeds a throwaway library with the samples (the first time) and opens it, so your real data is never touched:

```bash
./scripts/run-mac-app.sh /tmp/papertack-dev-library
```

The `-PaperTackLibraryPath` argument only works in debug builds. Otherwise the library lives in `~/Library/Application Support/PaperTack/Library`, inside the app's container when sandboxed.

```bash
scripts/swift.sh run papertack-samples Samples
```

This regenerates the synthetic sample documents.

```bash
scripts/swift.sh run papertack-seed /tmp/papertack-dev-library Samples/*.pdf Samples/*.png Samples/*.jpg --password sample
```

This imports files into a library folder through the real importer, so a dev app or Simulator run starts with content. Add `--crop x,y,w,h` (fractions of the original) to crop every imported page.

### iOS UI tests

```bash
./scripts/ui-test-ios.sh
```

This seeds `/tmp/papertack-uitest-library`, regenerates the Xcode project and runs the `PaperTack-iOSUITests` XCUITests headless in the Simulator. Pass a simulator UDID to choose the device.

### iOS Simulator app

```bash
./scripts/build-ios-sim-app.sh
```

This regenerates the Xcode project, builds the `PaperTack-iOS` app for the Simulator and prints its path. (A hand-assembled bundle lacks the entitlements section the Files picker needs.) Install and launch it with `xcrun simctl install <device> <printed path>` and `xcrun simctl launch <device> com.example.papertack`. Debug builds accept `-PaperTackDebugOpenItem <document name>`, `-PaperTackDebugShowExport YES` and `-PaperTackDebugShowCrop YES` to open screens without tapping, and `-AppleLanguages "(fr)"` to switch language. Screenshots of a dual-display simulator need `--display=primary`.

## Xcode project

The Xcode project is generated from `project.yml` and is not checked in:

```bash
brew install xcodegen
xcodegen generate
open PaperTack.xcodeproj
```

Schemes: `PaperTack-iOS` (iPhone and iPad, one target) and `PaperTack-macOS` (native AppKit/SwiftUI app, not Catalyst). Both share the bundle identifier `$(PAPERTACK_BUNDLE_ID)` so they can be sold as one universal purchase.

To check that the shared code compiles for iOS without the app project:

```bash
xcodebuild -scheme PaperTackUI -destination 'generic/platform=iOS Simulator' build
```

## Signing placeholders

`Config/Base.xcconfig` uses the placeholder `com.example.papertack` and an empty team. Put real values in `Config/Signing.local.xcconfig`, which is git-ignored:

```
PAPERTACK_BUNDLE_ID = com.yourcompany.papertack
PAPERTACK_TEAM_ID = ABCDE12345
```

The remaining manual Apple setup (App IDs, iCloud container, StoreKit products) is listed in [docs/APPLE_SETUP.md](docs/APPLE_SETUP.md).

## Supported platforms

| Platform | State |
|---|---|
| macOS 14+ (native) | Builds and runs as a development bundle. Import, library, page editing and export are covered by automated tests; core library and document flows have been checked manually with disposable data. |
| iOS 17+ (iPhone) | Builds for the Simulator and devices. Library, scanning, document, OCR, annotation and export workflows are covered by Simulator UI tests; camera hardware is not part of the automated suite. |
| iPadOS 17+ | Uses the same native target with adaptive layouts. Home, document, OCR, annotation and export workflows are covered by iPad Simulator UI tests. |
