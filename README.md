# PaperTack

<p align="center">
  <img src="docs/images/readme/mac-document.png" alt="PaperTack on Mac: a lecture PDF open with highlights, page thumbnails and the Document Tools panel" width="720">
</p>

<p align="center">
  A native document scanner, notebook and PDF workspace for iPhone, iPad and Mac.
</p>

<p align="center">
  Scan paper on iPhone, organize and annotate on iPad, then edit and export wherever you work.
</p>

PaperTack is designed around a simple promise: your documents should feel as easy to work with as a notebook, without giving up the power of a serious PDF tool. It is built with SwiftUI and Apple frameworks, with shared document logic across iOS, iPadOS and macOS. The interface is localized in English, French and Spanish.

"PaperTack" is a placeholder working name, not a cleared trademark. Branding lives in `Sources/PaperTackCore/Brand.swift` and `Config/Base.xcconfig`.

**Status:** active development. Core scanning, import, library, notebook, annotation, recognition and export workflows are implemented and covered by unit and Simulator UI tests. The app is not production-ready yet; see [docs/IMPLEMENTATION_PLAN.md](docs/IMPLEMENTATION_PLAN.md) and [docs/TEST_MATRIX.md](docs/TEST_MATRIX.md) for the current scope and evidence.

## Screenshots

The design is calm and native: familiar Apple navigation, generous spacing, focused tool panels and a workspace that adapts between phone, tablet and Mac. These are screenshots of the current build, taken with a library of made-up sample documents.

<p align="center">
  <img src="docs/images/readme/iphone-home.png" alt="PaperTack Home on iPhone with recent documents and folders" width="30%">
  <img src="docs/images/readme/iphone-document.png" alt="A recipe PDF open in the PaperTack editor on iPhone" width="30%">
  <img src="docs/images/readme/iphone-export.png" alt="The Export sheet on iPhone with PDF, JPEG, PNG, HEIC, TXT and Word formats" width="30%">
</p>

<p align="center">
  <img src="docs/images/readme/ipad-library.png" alt="All Documents on iPad in grid view, with folders and page thumbnails" width="48%">
  <img src="docs/images/readme/ipad-document.png" alt="A PDF open on iPad with the Document Tools panel" width="48%">
</p>

<p align="center">
  <img src="docs/images/readme/mac-library-dark.png" alt="All Documents on Mac in Dark Mode" width="720">
</p>

## What PaperTack can do

- **Scan and import:** capture paper with the native camera flow, review each capture before saving, or import PDFs and images from Files and Photos.
- **Organize a library:** use folders, recent documents, search, selection actions, merge, duplicate, move, color labels and page extraction.
- **Work like a notebook:** create blank, lined or grid notebooks, add pages, and keep edits reversible with document undo and redo.
- **Annotate documents:** draw ink, add text, shapes, stamps, signatures, comments and text markup. Markup remains editable after reopening.
- **Recognize text:** run on-device OCR in English, French or Spanish, search recognized text, and export searchable PDFs.
- **Edit pages:** crop, reorder, split, rotate and manage pages without modifying the original asset.
- **Export and share:** save or share PDF, JPEG, PNG, ZIP and plain-text outputs, with page ranges, quality controls and password protection where supported.
- **Handle more than PDFs:** keep unsupported files with their original bytes and preview them through the system viewer; supported Word, Excel and text imports become editable page-based documents.
- **Protect document limits:** PDFs with author restrictions can be opened while their copy, print and fill limits are preserved during export.

## Feature tour

| Area | Included today |
|---|---|
| Capture | Native camera scanning, photo import, review-before-save, crop and enhancement |
| Library | Folders, search, recent documents, file items, selection mode and bulk actions |
| Reading | Page navigation, thumbnails, text selection, find, bookmarks, two-page view and Night Mode |
| Editing | Crop, page reorder, split, merge, notebook pages, ink and reversible history |
| Markup | Text highlight/underline/strike, shapes, stamps, signatures and comments |
| Intelligence | On-device OCR and searchable PDF/text export |
| Output | PDF, images, ZIP and text export; Files, Copy and Share destinations |
| Platforms | Native SwiftUI apps for iPhone, iPad and Mac; English, French and Spanish |

## Why it is built this way

- Originals are immutable; edits are stored as page transforms and history.
- SQLite is the single authority for metadata, while assets are durable, content-addressed files.
- Page geometry is shared across rendering, ink, text and OCR so coordinates stay consistent.
- The app uses Apple frameworks and system SQLite with no third-party runtime dependencies.

## Layout

| Path | What |
|---|---|
| `Package.swift` | Swift package with all shared code, tests, a dev Mac executable and the sample generator |
| `Sources/PaperTackCore` | Domain model, page geometry, sort keys, branding |
| `Sources/PaperTackStore` | SQLite metadata store, content-addressed asset files, migrations, recovery |
| `Sources/PaperTackImport` | PDF/JPEG/PNG import, validation, password-protected PDFs |
| `Sources/PaperTackRender` | Page rendering (vector PDF, upright images, filters) |
| `Sources/PaperTackExport` | PDF, JPEG, PNG and ZIP export |
| `Sources/PaperTackUI` | Shared SwiftUI views, view models, localization (en/fr/es) |
| `Apps/Mac` | Native macOS app entry point, Info.plist, entitlements |
| `Apps/iOS` | iPhone/iPad app entry point and Info.plist |
| `project.yml` | XcodeGen spec for the iOS and macOS app targets |
| `Tests/` | Swift Testing suites and synthetic fixtures (`Tests/Support`) |
| `Samples/` | Synthetic sample documents (regenerate with `swift run papertack-samples Samples`) |
| `docs/` | Spec, architecture, plan, test matrix, Apple setup, release checklist, handoff |

## Requirements

- macOS 14 or later to run the Mac app. Development so far used macOS 26.6.2 on Apple silicon.
- Swift 6 toolchain. Command Line Tools 26.2 (Swift 6.2.3) is enough for the package, its tests and the dev Mac app.
- Full Xcode for the iOS/iPadOS app, simulators, sanitizers, StoreKit testing, archives and String Catalog tooling. Verified with Xcode 27.1.
- Deployment targets are iOS/iPadOS 17.0 and macOS 14.0, set by `CKSyncEngine` and the Observation framework. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#platform-and-deployment-targets).

No third-party dependencies. Everything uses Apple frameworks and the system SQLite.

## Document tools

In **All Documents** or a folder, use **Select** to choose several documents, then **More** for merge, duplicate, color label, move or delete. Merge opens a sheet where you name the new document and arrange the source documents. A document’s **⋯** menu also offers **Duplicate**, **Extract Pages**, and **Color Label**. Extraction copies the pages you select in their original order. The source documents remain unchanged and the new documents remain editable.

PaperTack also keeps general files with their original bytes and filename. Tap a file in the library or Recent to open the system Quick Look viewer; use Info for file details, Share and Save a Copy. Previews use disposable copies, and supported formats depend on the operating system. Page-based documents keep the editable document view.

Open a document’s **More → Annotate Text** to highlight, underline or strike through whole recognized lines on the current page. If necessary, use **Recognize Text** in the sheet first. Select a style and one or more lines, then **Apply**. Marks are editable ink, support document undo/redo, and survive reopening and export. Choose a preset or custom color before applying. Use **More → Manage Markup** to select saved highlights or drawn strokes, apply a new color or remove them. Each action supports document undo/redo. Whole-line selection is supported; word-level selection remains planned.

Create a notebook from **Tools → New Notebook** with blank, lined or grid A4 paper. In the editor, use **Add or Replace Pages → Add Notebook Page…** (or the wider layout’s **More** menu) to insert a page after the selected page. Choose its paper, then Create. Notebook **More → Undo/Redo** supports reversing page insertion; reopening and PDF export preserve the added pages.

Use **More → Shape** to add an outlined rectangle, ellipse, line or arrow. Drag on the preview or expand Position to place it, then choose its color and line width. Shapes save as ink, appear in PDF/image exports, and support Undo/Redo. Use Manage Markup to recolor or remove saved shapes; dedicated shape resize handles are not included.

Use **More → Stamp** for checkmark, cross, and star symbols. Drag or use Position to place and size the symbol, then choose its ink color and line width. Stamps support the same export, recoloring, removal, and Undo/Redo as shapes. Text and custom-image stamps are not included yet.

Use **More → Comments** to add private comments to the current page. Tap a comment to edit or delete it; the sheet’s More menu offers Undo and Redo. Comments survive reopening and document duplication. They stay in PaperTack and are not included in PDF or image exports.

Real text recognition (English, French and Spanish), recognized-text search and searchable PDF export are implemented. The broader feature request is tracked in [the expansion roadmap](docs/FEATURE_EXPANSION.md): ZIP extraction/creation and Photos/HEIC import are also implemented; richer PDF editing, additional conversions, cloud providers, media, browser and VPN remain future workstreams.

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
