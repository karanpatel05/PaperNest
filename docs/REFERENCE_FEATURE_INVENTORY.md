# Reference feature inventory (owner's screenshots, 2026-10-21/22)

**For Codex, to continue the expansion.** Written by Claude on 2026-10-22 from ten screenshots the owner supplied of *Documents by Readdle* (iPhone and iPad App Store listing, in-app screens and paywall). The owner's instruction was: **"I want all these features."**

This file is the capability record behind [FEATURE_EXPANSION.md](FEATURE_EXPANSION.md), which keeps the delivery order (F1–F9). Nothing here changes `CLAUDE_CODE_PROMPT.md`, which stays as written.

**Scope confirmed again on 2026-10-23:** after reviewing the Convert Files / Enjoy Media picture and its feature-by-feature status, the owner said **“All features to pipeline including media.”** Every identified feature in this inventory remains in scope. Media rows 42–44 are explicit deliverables; see the F7a–F7d breakdown in FEATURE_EXPANSION. This confirmation does not mark planned tools as built.

## How to use this file

- It is a **capability reference, not a design reference.** PaperNest keeps its own Clean & Native look ([CLEAN_NATIVE_DESIGN.md](CLEAN_NATIVE_DESIGN.md)) and the owner's mockups in `docs/design/mockups/`.
- The screenshots in `docs/design/reference/` are the competitor's copyrighted material. They are **research input only**: never ship their images, icons, screenshots, copy or brand in PaperNest, and never copy their marketing claims ("50+ premium actions", "30+ professional tools", "115M+ downloads", "558K ratings", "Editors' Choice", "Powered by seamlessly integrated AI"). PaperNest states only what PaperNest actually does.
- Feature rows below are paraphrased observations of what the reference app claims or shows, not transcriptions.
- **A capability listed here is not a promise that it works in PaperNest.** The status column is the truth; `docs/TEST_MATRIX.md` is the evidence.

## Source images

| File | What it shows |
|---|---|
| `docs/design/reference/01-paywall-trial-timeline.png` | Paywall: "How your free trial works" timeline, price, CTA |
| `docs/design/reference/02-app-store-description.png` | Full App Store description, section by section |
| `docs/design/reference/03-secure-browsing-vpn.png` | "Secure browsing" screenshot: VPN panel and built-in browser |
| `docs/design/reference/04-work-with-files-actions.png` | "Work with files": the file action sheet, compress, passcode |
| `docs/design/reference/05-convert-files-and-media.png` | "Convert Files" and "Enjoy Media" screenshots side by side |
| `docs/design/reference/06-tools-screen-full.png` | The Tools screen in full: every converter and PDF tool tile |
| `docs/design/reference/07-take-notes.png` | "Take Notes": weekly-plan template, ink, highlights, stickers |
| `docs/design/reference/08-edit-pdf.png` | "Edit PDF": Annotate/Insert/Draw/Pens tabs, colour picker |
| `docs/design/reference/09-manage-files.png` | "Manage Files": sidebar, My Files grid, import/create menu |
| `docs/design/reference/10-hero-positioning.png` | Hero card: the six headline capabilities |

---

## 1. What the reference app claims (App Store description, paraphrased)

**File manager** — browse, organise and manage local files and folders in one browser; rename and colour-tag them; import from a computer; download from the built-in web browser; work with iCloud, Dropbox, Google Drive and other cloud drives *without downloading first*.

**Archives** — unzip and extract ZIP and RAR on device; create ZIP archives from several files; compress large files and folders to save space.

**PDF editor, viewer and converter** — view PDFs, books and scans in a fast viewer; edit or modify existing text *inside* a PDF; highlight, add notes, place stickers; merge, split, rotate and reorder pages; convert PDF to Word, JPG, PNG, HEIC and more.

**Sign documents** — add a signature to contracts and forms; fill forms and place text, checkmarks and initials anywhere; store signed contracts and reach them from any device.

**File converter and compressor** — convert between PDF, DOCX, JPG, JPEG, PNG, HEIC, WEBP and more; compress PDFs, photos and files to get under email or upload limits; create PDFs from photos, scans or documents and convert them back to editable formats.

**Scanner** — scan receipts, books and documents with a built-in OCR scanner; save scans as searchable PDFs, locally or to a cloud drive.

**Also inside** — transcribe audio and video to text, then edit or export the transcript; a "Smart Eraser" that removes unwanted objects from photos; music and video playback; file transfer to a Mac or PC over Wi-Fi.

Hero card headline capabilities: organise files, edit PDF, take notes, convert files, enjoy media, and a large set of professional tools.

---

## 2. Screen-by-screen inventory

### 2.1 Manage Files (`09-manage-files.png`)

- Sidebar sections — **My Files**, **Tools**, **Browser**, **VPN**, **Recent Files**; then **CONNECTIONS**: Computer, Files (the OS file provider), Documents in iCloud, Dropbox, Google Drive, **Add Connection**; then **FAVORITES**, an empty drop target reading "Drag and drop files or folders here to add them to Favorites list".
- Content pane: a **grid of mixed item kinds** — a system "Inbox" folder with an item count, a "Photos" folder bound to Apple Photos, a "Cable Connections" folder, ordinary folders, and **arbitrary files with their real sizes** (`.txt` 2 KB, PDFs 4 MB / 24 MB, a video 350 MB with a duration badge, audio tracks). Each tile has a ⋯ menu.
- A floating **+** opens a combined sheet: **IMPORT** — Import from Photos, Add from iPadOS Files, Connect to Computer; **CREATE** — New Folder, PDF Note, Scan Document, Text File, Take Photo, Add Connection; **IMPORT FROM CLOUD STORAGE** — Dropbox.

**Implication for PaperNest:** the library must hold **arbitrary file items**, not only page-based documents, with real byte sizes, type-specific previews and a system Inbox. That is workstream **F2** and needs a schema design of its own — not dummy single-page documents wrapping a file.

### 2.2 Edit PDF (`08-edit-pdf.png`)

- Document toolbar tabs: **Annotate · Insert · Draw · Pens**, plus `+`, search, text-size control and ⋯.
- Annotate row: three highlight styles (highlight, underline, strikethrough), a text box tool, pen, colour swatch, eraser, a **note/comment** tool, a **stamp/sticker** tool and an image/sticker tool, with undo.
- Visible on the page: coloured highlights over running text, a hand-drawn circle, a sticky-note block with a bulleted list, an underline, and a photo placed in the page.
- A **Customize Colors** popover: full colour matrix, an eyedropper, PRESETS row and Restore.

**Implication:** highlight / underline / strikethrough over *recognised text runs* (not freehand), text boxes, notes, stamps and placed images, each independently editable, all in `PageGeometry` source space. Workstreams **F3** (annotation objects) and **F5** (true in-PDF text editing).

### 2.3 Take Notes (`07-take-notes.png`)

- A **weekly-plan template** with day rows (M/T/W/T/F/S) and a to-do column, written in ink.
- Mixed content on one page: handwriting, highlighter strokes in several colours, strike-through on completed items, arrows connecting blocks, an emoji sticker, and typed-looking headings.
- Toolbar: Annotate · Insert · **Draw** · Pens, with shape tools (lasso, rectangle, circle, line, arrow), pen/marker/eraser and undo.

**Implication:** notebook creation plus templates (the model and rendering already exist in PaperNest), shape tools, lasso selection and a pen/marker/eraser palette. Workstream **F3**, building on the existing `InkCanvas` work — **do not regress it**.

### 2.4 Tools screen (`06-tools-screen-full.png`) — the full tile list

This is the single most useful screenshot: it enumerates the product's tool surface.

| Group | Tiles |
|---|---|
| **Pro Converter — Convert to PDF** | Image to PDF, Spreadsheet to PDF, Document to PDF, Presentation to PDF, Text to PDF, Merge to PDF |
| **Pro Converter — Convert from PDF** | PDF to Image, PDF to Excel, PDF to Word, PDF to PowerPoint, PDF to Text |
| **PDF Editor** | Manage Pages, Sign PDF, Reduce File Size, Edit PDF, Merge PDFs, Set Password, Annotate, Redact PDF, Fill Form |
| **Photo Tools** | (partly cut off; at least three tiles, one of which is the object remover) |

**Implication:** PaperNest's own Tools screen is the natural home for F1's merge/extract and everything after. Our rule stands: **a tile appears only when the tool works.** No greyed-out marketing tiles.

### 2.5 Convert Files and Enjoy Media (`05-convert-files-and-media.png`)

- Converter screenshot caption: convert to and from PDF, and convert to MP3.
- Media: a **music player** (artwork, scrubber, elapsed/remaining, shuffle/repeat, previous/play/next, a PLAYER / LIBRARY segmented control, a speed control showing 0.8× / **1.0×** / 1.25×), a **video player** with a fit/fill control and picture-in-picture, and an audio **library list** showing MP3s with size and date.

**Implication:** workstream **F7**. Background playback, resume position, playlists and per-format support need to be verified per platform rather than assumed.

### 2.6 Work with files (`04-work-with-files-actions.png`) — the file action sheet

Caption: Zip & Unzip · Scan · Protect with a passcode. The long-press/⋯ sheet on a 129.6 MB `.MOV` contains:

- A header row of four round actions: **Nearby**, **Share**, **Email**, **upload to cloud**.
- **Transcribe to Text** (badged **New**), **Convert to MP3**, save to **Photos**, **Copy to**, **Move**, **Rename**.
- **Compress** (callout), **Delete** (destructive), **Highlight with Color**, **Add to Favorites**, **Show Info**.

**Implication:** per-item actions are kind-aware (Convert to MP3 and Transcribe only make sense for media). "Highlight with Color" is the same idea as PaperNest's new **colour labels**, already shipped in the F1 slice. "Show Info" is the file-details sheet **F2** needs. Nearby/Email/cloud upload are share destinations.

### 2.7 Secure browsing (`03-secure-browsing-vpn.png`)

- **Built-in browser**: address bar with a VPN pill, tabs, a page open, a **Downloads** panel listing in-flight downloads with size and percent complete, a **Save Page** action, and share/RSS buttons.
- **VPN**: a world map, a big power button reading **STOP**, a session timer (`00:00:10`), and purpose chips — Video Streaming, Music Streaming, Sports Streaming, Unblock Gaming.

**Implication:** workstreams **F8** (browser + download manager + save page as PDF) and **F9** (VPN). F9 is a *service*, not a UI: it needs a provider, entitlement, provisioning, billing and a privacy position before any of it is shown. Do not build a VPN screen that does not connect.

### 2.8 Hero positioning (`10-hero-positioning.png`)

Six headline capabilities: organise files · edit PDF · take notes · convert files · enjoy media · a large professional-tool set. Useful as a **grouping** for PaperNest's own Tools screen and onboarding; the numbers and awards on that card are theirs, not ours.

### 2.9 Paywall and trial (`01-paywall-trial-timeline.png`)

Reference flow, for **M5** when it is built:

- Title "How your free trial works", with a four-step vertical timeline: **Install & Set up** (done) → **Today: Get Instant Access** → **Day 5: Trial Reminder** (email/notification that the trial is ending) → **Day 7: Trial Ends**.
- Footer: **$9.99/month · 7-day free trial**, "Recurring billing · Cancel anytime", a primary **Try for $0.00 now** button, and **Restore purchases**.
- A close (×) button is present — the paywall is dismissible.

**Rules for PaperNest's paywall (from the brief and CLAUDE.md):**
- Prices come from **StoreKit**, never hard-coded. The $9.99 above is the reference app's price and is **not** a decision for PaperNest — the owner sets pricing and trial length.
- "Day 5: Trial Reminder" is a real obligation: it needs a scheduled local notification and/or email, or the screen must not claim it.
- Restore must actually restore. Documents stay readable and exportable after a subscription lapses.
- No fake purchase flow and no mock entitlement state, ever.

---

## 3. Capability checklist

Every row was checked against the code and the commits on 2026-11-29; a date in a row says when that part landed. **Done** = implemented *and* recorded in TEST_MATRIX. **Partial** = only the stated subset. **Planned** = not implemented.

| # | Capability | Status in PaperNest | Workstream |
|---|---|---|---|
| 1 | Browse/organise folders, rename, sort, search, favourites, recent, trash | **Done** for page-based documents | M1 |
| 2 | Colour labels on items | **Done** (schema v4, seven colours) | F1 |
| 3 | Multi-select, duplicate, batch move/delete | **Done** | F1 |
| 4 | Merge documents with an explicit order | **Done** | F1 |
| 5 | Extract pages into a new editable document | **Done** | F1 |
| 6 | Split a document into one file per page | **Done** (2026-10-22) | F1 follow-up |
| 7 | Bulk share / export a selection as one ZIP | **Done** (2026-10-22). Size-reduction presets are row 35, not this | F1 follow-up |
| 8 | Arbitrary file items (any type) with real size and previews | **Partial (checked 2026-11-29)** — a file's details sheet shows a picture of its contents (2026-11-02); the library grid still shows the type symbol, and nothing is cached. Earlier: **Partial** (2026-10-22) — any type imports, shows its size/type symbol and opens in system Quick Look. **Engine for grid/list thumbnails done 2026-10-28:** `FileThumbnail.image(at:boundedBy:scale:)` asks Quick Look for a picture of the contents and answers `nil` when there is none — it asks only for `.thumbnail`, never `.icon`, because `.all` returns a generic 512×512 type icon for anything unreadable and that is the symbol the grid already draws. A stored asset is `<sha>.bin`, which Quick Look refuses, so the caller stages a copy named from `originalFilename` or from `UTType(uti)`. **A UI calls it from 2026-11-02:** the file details sheet shows a real picture of the contents where it showed the type symbol, falling back to that symbol when the system has no preview. The staged copy now borrows an extension from the item's recorded `uti` when its name has none, since the system refuses to look inside a file whose name says nothing. **The library grid still shows the symbol** (one line in `LibraryView.swift`, which Codex has uncommitted changes in), nothing is cached, and iOS behaviour is unmeasured, so this stays Partial. | F2a |
| 9 | File details / "Show Info" sheet | **Done** (2026-10-22) — kind, original name, size, dates, Share, Save a Copy | F2a |
| 10 | Import from Photos | **Done (2026-11-24)** — pictures and videos. Import → Photos… copies a video out of the picker as a file, never into memory, and keeps it as a file item; a video's Info sheet offers Save to Photos. Earlier: **Done** for images (2026-10-22); video needs a streaming transfer and is still open | F2c |
| 11 | System Inbox folder | **Done 2026-11-23** (iPhone and iPad Simulator; the system's own hand-over not driven, see `docs/TEST_MATRIX.md`): files sent from other apps ("Open in PaperNest", Copy to PaperNest in the share sheet, AirDrop) land in a folder called Inbox, made the first time one arrives (`FolderID.inbox`). Not on the Mac yet | F2 |
| 12 | Create ZIP from a selection | **Done** (2026-10-22) — documents as PDFs, files byte for byte, from the selection bar, the Tools screen and the Settings backup | F2b |
| 13 | Extract ZIP | **Done** (2026-10-22) — traversal, symlink, encryption, expansion-ratio and total-size limits, each with an adversarial test | F2b |
| 14 | Extract RAR | **Planned** — licensing question first; creation is *not* requested | F2 |
| 15 | PDF/page viewer | **Done** | M1 |
| 16 | Rotate, reorder, delete, add pages | **Done** | M1 |
| 17 | Crop | **Done** | M1 |
| 18 | Rescan / replace a page | **Done** (file path; camera path needs a device) | M1 |
| 19 | Freehand ink, Apple Pencil on iPad | **Done, first slice** (`InkCanvas`, undo, export) — **preserve this** | M3/F3 |
| 20 | Highlight / underline / strike through text | **Done (2026-11-23)** — select words (letter-precise on a digital PDF, word-precise on a recognised scan) and Highlight, Underline or Strikethrough exactly them, in preset or custom colours. The marks are editable PaperNest ink: the lasso moves, resizes, recolours, copies and deletes them (2026-11-23), and a mark can carry a link to a page or a web address (2026-11-23). An export draws them on the page; they are not PDF highlight annotations. Earlier: **Partial** (2026-10-24) — whole recognized lines, editable ink, undo/reopen/export covered by unit tests; iPhone/iPad Simulator workflows pass in en/fr/es. Native Mac annotation interaction remains unrun. F3b preset/custom colors and saved-ink selection/recolor/removal are implemented; iPhone/iPad preset-manager workflows pass in en/fr/es. System custom-picker interaction remains unrun. **Word-level boxes now exist** (2026-10-27): recognition carries each line's words with their own boxes, from Vision rather than from dividing the line box by character count, so a screen can select one word instead of the sentence around it. Results recognised before this have no words and fall back to the line — nothing is recomputed behind the user's back. **A selection UI arrived 2026-11-12** (reader feature R2, `docs/FEATURE_EXPANSION.md`): press and hold or drag across the words of a page, then Highlight, Underline or Strikethrough exactly what is selected — letter-precise on a digital PDF, word-precise on a recognised scan. Verified on iPhone and iPad Simulators; the Mac was built and not seen. **Moving/resizing marks outside PencilKit and semantic annotation objects remain planned.** | F3 |
| 21 | Notes/comments, stickers, shapes, inserted text and images | **Done (2026-11-26)** — page comments with replies, placed at a spot or for the whole page, exported as PDF notes and taken in from a PDF's own notes (2026-11-23/24); shapes; text boxes typed on the page, moved and resized, exported as real text and found by search (2026-11-01 to 11-03); pictures placed from Photos or Files (2026-11-03); text and image stamps (2026-11-17); a sticker library (2026-11-13); callouts (2026-11-26); and lasso edits on all of them (2026-11-23). Earlier: **Partial** (2026-10-25) — private per-page comments (add/edit/delete, guarded undo/redo, kept out of PDF/image exports, schema v7) and outlined rectangles/ellipses/lines/arrows saved as editable ink with preview placement, colour and width. **Placed images are painted and exported as of 2026-10-28:** `PageRenderer.draw` takes `[PageLayer]` built from the page's own `zKey` order, so an image over a stroke covers it and a stroke over an image covers that. It also closed a silent one — `PDFPassThrough.isUntouched` asked `hasInk`, so a PDF page carrying only a placed image was copied from its source on export and the image vanished; the condition is now `hasPaintedObjects`, which the coming text boxes and stamps will also need. A guarded `LibraryStore.placeImage(_:on:frame:)` writes one as of the same day: the asset row and the page object land in **one transaction**, so the sweeper cannot take the bytes in between — proven by removing the row insert and watching the test fail — and non-image bytes, an empty frame or a missing page are refused without writing anything. **No UI places one yet, and there is no undo entry, move, resize or rotation** — `PlacedImage` holds an asset and a frame and nothing else, and the image is stretched to fill the frame rather than letterboxed. **Text boxes paint and export as of 2026-11-01**, and in an exported PDF the words are **real selectable text** rather than a picture of text — read back with PDFKit to prove it. One font (Helvetica, hard-coded, since `TextBox` has nowhere to put a typeface), text longer than its box is clipped silently, and **the words do not reach the search index**, which is store work. **The typed words are findable from 2026-11-02**: indexed on the same page write that saves them, under the `text` field that composition already used — and a **page comment stays private**, with a test that was proven able to fail after the first version of it passed even with comments deliberately indexed. No backfill, and search answers with items rather than pages. **Stickers and stamps remain planned, and no UI lets anyone type on a page.** Post-save shape resize handles and exported positioned PDF comment annotations are separate work | F3 |
| 22 | Notebook creation, templates, planners | **Partial** (2026-10-25) — Tools creates a one-page blank/lined/grid A4 notebook and opens the existing editor, and further blank/lined/grid A4 pages can be inserted after the selected page with guarded undo/redo. **Nine papers since 2026-11-17**: dotted, Cornell, checklist, meeting, weekly planner and form join them, a meeting or planner page arriving with editable headings in the reader's language (the planner's days from their calendar). **User-made templates since 2026-11-17**: any page can be saved as a template from Insert and added to any notebook (kept on this device, not synced). Notebook-specific navigation remains | F3 |
| 23 | Visual fill & sign, saved signatures, initials, checkmarks | **Done (2026-11-25)** — the Sign panel saves and places signatures and initials (2026-11-23), with today's date and a printed name under them (2026-11-24). Fill Form fills a PDF's own text fields, checkboxes, radio buttons, dropdowns and date fields (2026-10-27 to 11-23). On a PDF with no form, Find Fields to Fill outlines its blanks and fills them with text boxes and ticks (2026-11-25). A placed signature is still a picture of one, never a cryptographic signature; Document Tools → Signatures checks the digital signatures a PDF already carries (2026-11-25). Earlier: **Partial** (2026-10-27) — **saved signatures work in the engine**: ink captured once, kept at schema v9, and placed again on any page with its **aspect ratio preserved** (a stretched signature is a different shape from the one the person drew). Checkmarks already shipped as symbol stamps. **It is a picture of a signature, not a cryptographic one** — no certificate, no timestamp, nothing attested; the honest verb is *placed*, and no screen may say "signed" or "verified". No UI, and initials and typed fill-in remain planned | F3 |
| 24 | Interactive PDF form fields preserved | **Done for an unedited document (checked 2026-11-29).** An untouched form is handed back as it came, or written again under a password or reader limits with its fields and answers (2026-11-18, 11-23), and it stays fillable when comments are added. PDFKit's save drops a form's scripts (date formats, checks, totals) on the password and limits paths, and the export sheet says so (2026-11-23). Still lost when the document is rebuilt. Earlier: **Done for an unedited document (2026-11-04).** Measured 2026-11-03 as broken — widgets survived, the catalog `AcroForm` did not, so fields looked right and were dead — because PDFKit cannot carry a catalog across when pages are copied into a new document. Fixed by not rebuilding: when every page is an untouched page of one source file in its own order, the export is that file byte for byte, so forms, links, bookmarks and fonts all survive. **Still lost when the document is rebuilt**: a crop, rotation, different paper, a reorder, a subset, anything painted on a page, or a password. Radio groups, `/Kids`, signature fields and XFA untested. | F5 |
| 25 | Edit existing text and images inside a PDF | **Partial (2026-11-24)** — Edit Text covers selected words with a patch of the paper's colour and retypes them in place, in their own size and nearest style; Edit Picture lifts a picture out to move or resize it, and Remove Picture covers it. An edited page exports as a picture with the new words as real text and the page's other words as an invisible layer, so the old words are gone from the file. The PDF's own content stream is not edited; that still needs an engine decision. Pro. Earlier: **Planned** — needs an engine decision | F5 |
| 26 | Permanent redaction (content removed, not covered) | **Partial — engine (2026-10-27) and a one-page screen (2026-11-17); Pro since 2026-11-17**. `PageRedaction.redactedPNG` flattens the page to pixels and paints the regions, so the words are not in the bytes at all; adversarial tests check the text is gone and the pixels are black, not that a rectangle was drawn. `LibraryStore.forgetReplacedContent(for:)`, `deleteRecognition(for:)` and `isAssetReferenced(_:)` let the original be swept and the recognised words deleted. **Three honest limits:** a digital PDF loses selectable text across the whole page, not just the redacted part; a **shared** original is kept because another page needs it, and that is reported rather than hidden; and deleting a file does not scrub the disk. **Now callable as one operation** (2026-10-27): `PageRedactor.redact` renders, stages, replaces the page's content, deletes the recognised words, forgets the undo history and deletes the original — reporting `originalStillInLibrary`, where **true is the unsafe answer**, because a shared original cannot be deleted and the words stay reachable through the other page. `LibraryStore.deleteAssetIfUnreferenced` is targeted rather than a sweep. **A screen since 2026-11-17**: Document Tools → Redact marks areas, reviews the engine's own picture with what applies (the whole page becomes a picture, its text goes, a shared original survives, synced copies are not reached, no Undo), and applies; ink, text boxes and placed pictures over the areas are removed in the same operation, private comments stay. Not done: redacting search results or across pages, removing iCloud copies | F5 |
| 27 | Set a PDF password / encrypted export | **Done (2026-11-23)** — the export sheet sets a password on a PDF (2026-11-03) and lets the person exporting turn off printing or copying, with or without one (2026-11-23). Limits that stay: AES-128, not AES-256; the password must be ASCII, and the sheet says so in the reader's language; reader limits hold only in apps that keep them, and the sheet says that too. Pro. Earlier: **Partial** (2026-10-27) — protected PDFs import, and `Exporter.export` now takes an optional password and writes a PDF that needs it to open. **It is AES-128** (`/V 4 /R 4 /Length 128 /AESV2`), read out of the written bytes and pinned by a test — not RC4, and not the AES-256 of revision 6, which Apple's APIs do not expose. Revision 4's key derivation is fast, so the strength is the password, and the wording on any screen must say so. User and owner passwords are both set, because a document opens with either. No UI; permissions (print/copy flags separate from opening) are not settable; the password must be ASCII, since even a Latin-1 one failed to write; and only its first 32 bytes are honoured | F3/F5 |
| 28 | App lock (passcode / biometric) | **Done 2026-11-23** (iPhone and iPad Simulator; the real Face ID / passcode prompt not answered): Settings → Privacy → Require Face ID, the device's own owner check, at launch and after a chosen time away. It hides the library; it does not encrypt it. Not on the Mac yet | F3 |
| 29 | Scanner with OCR, searchable PDF | **Partial (checked 2026-11-29)** — the scanner, OCR and searchable PDF work, with Book, Whiteboard and ID / Card modes and advice after each capture (2026-11-16 to 11-19). No real camera has been used. Earlier: **Partial** — camera wrapper and import exist; **OCR and searchable-PDF export both work** (2026-10-22); the real-camera test is still open | M4/F4 |
| 30 | Text search across documents | **Done (checked 2026-11-29)** — titles, recognised text (corrections included, 2026-11-16), the text digital PDFs carry, typed text boxes (2026-11-02), handwriting read in the background (2026-11-20) and what was said in recordings (2026-11-25). Hits name the page and show the words around the match (2026-11-16). Earlier: **Done** for recognized text and titles (2026-10-22) and for the text digital PDFs already carry (2026-10-25); typed notes follow with F3 | F4 |
| 31 | Images ↔ PDF (JPEG, PNG) | **Done** | M1 |
| 32 | HEIC and WEBP | **Partial** (2026-10-27) — HEIC import and conversion to PDF implemented (2026-10-22), verified against ImageIO. **WebP import now works too**, added only after checking: `CGImageSourceCopyTypeIdentifiers` lists `org.webmproject.webp` and `CGImageDestinationCopyTypeIdentifiers` lists **no** WebP at all. So the support is asymmetric and settled, not pending — **converting *to* WebP is impossible with system frameworks** and needs a third-party encoder (libwebp), with the licensing and binary-size decision that implies. An animated WebP decodes to its first frame; that is not animation support. Schema **v8** widens the asset-kind constraint; next migration must be v9. **HEIC export now works** (2026-10-27), measured the same way: ImageIO's HEIC support is symmetric, and on a 1600×2000 page HEIC is 94,742 bytes against 284,377 as JPEG and 209,699 as PNG, with the requested dpi preserved. A test reads the written bytes back, because the old `format == .jpeg ? .jpeg : .png` would have put PNG bytes in a `.heic` file. **Compatibility is the caveat and JPEG stays the default** — HEIC is the format most likely to reach somewhere that cannot open it. The export sheet offers HEIC since 2026-11-03, and Save to Photos takes it since 2026-11-23 | F2c/F4 |
| 33 | Office → PDF (DOCX, XLSX, PPTX), TXT → PDF | **Reopened by the owner on 2026-11-15** ("all files show be editable"): text and RTF files import as pages everywhere; Word (`.docx`, `.doc`) and Excel (`.xlsx`) on iPhone and iPad, Word on the Mac (FEATURE_EXPANSION, top note). Excel on the Mac, `.xls` and PowerPoint stay files. Before that: **Dropped by the owner on 2026-10-28** ("I guess we can drop idea for file conversion"): no further work on Office-format conversion in either direction. Spreadsheet/Document/Presentation → PDF is **closed**, which also settles what no engine could do honestly: Apple's frameworks have no Office converter, and Quick Look offers a single first-page thumbnail rather than a document. **TXT → PDF already ships and is untouched** unless the owner says otherwise. Previously: **Partial** (2026-10-26) — **TXT → PDF works in the engine**: CoreText pagination, wrapping, real extractable text so the result is searchable and annotatable, and an explicit conversion that leaves normal `.txt` import keeping the file as itself. No UI, and the layout is fixed (Helvetica 11pt, A4, 54pt margins). Office formats need a real renderer and remain F5 | F4/F5 |
| 34 | PDF → Word / Excel / PowerPoint / Text | **Checked 2026-11-29:** the export sheet offers TXT and Word since 2026-11-03, and Word has a second layout, Page Images, since 2026-11-16. No .docx is recorded as opened in Word or Pages. **Dropped by the owner on 2026-10-28** ("I guess we can drop idea for file conversion"): no further work on Office-format conversion in either direction. PDF → Excel and PowerPoint are **closed**; they would have been heuristic reconstruction presented as conversion. **PDF → plain text and basic Word already ship and are untouched** unless the owner says otherwise. Previously: **Partial** (2026-10-26) — PDF/scan → **plain text and basic Word (.docx)** both work in the engine, from recognized text and the text digital PDFs carry, with page breaks and a refusal when there is no text; no UI for either and **nobody has yet opened a .docx in a word processor**. A digital PDF's text now keeps its lines (2026-10-27): it is read from the page's own file rather than from the search index, which also fixes a second fault — export used to depend on the background indexer having run, so a PDF exported soon after import was refused as having no text at all. The Word output is words-in-paragraphs, not layout. Excel and PowerPoint remain, and retain-layout versus editable-output are still separate modes | F4/F5 |
| 35 | Compression presets with before/after size | **Done for documents (2026-11-15)** — Document Tools → Compress (Pro) offers the presets and shows the real sizes before and after, on iPhone, iPad and Mac; a file that cannot shrink is handed back untouched (2026-11-04). Engine only, with no screen: compressing a PDF file item, a selection into an archive, and HEIC output. Earlier: **Partial** (2026-10-26) — engine presets (light/strong/smallest) produce a smaller PDF and report measured before/after bytes, reporting no saving honestly when a source cannot be reduced. **Scanned PDFs now compress too** (2026-10-26): a page with no text of its own is re-encoded, kept only when it beats the page it replaces — 193,043 → 113,235 at Strong, 56,430 at Smallest. A page *with* text is never rasterized, and most scanner apps embed an invisible OCR layer that counts as text, so only image-only scans benefit; Light (300 dpi) upsamples most scans and leaves them alone. **PDF file items compress too** (2026-10-27), by the same rule: 193,043 → 111,920 at Strong, 55,115 at Smallest, while a digital PDF comes back readable and reports no saving. **Image-format output now exists** (2026-10-27): `compress(fileNamed:data:preset:format:)` can write HEIC instead of JPEG, about a third the size at the same quality. **JPEG stays the default** — compression exists to make a file easier to send, and a HEIC the recipient cannot open is worse than a larger JPEG — so the caller opts in. The PDF path is unaffected, since HEIC is not a PDF image filter. **Archive compression now works too** (2026-10-27), which closes the row's engine work: `exportArchive(…preset:)` applies a preset across a selection, returning the ordinary output rather than inventing a "before" the caller already knows. **Nothing is ever dropped** — anything that cannot be compressed goes in as it was — and **nothing is grown**, so a re-encode that came out bigger is discarded. Non-image files keep their bytes exactly; a re-encoded image changes extension. No UI for any of it | F2/F4 |
| 36 | Bookmarks, reading mode, book formats | **Partial (checked 2026-11-29)** — bookmarks (2026-11-13), Contents from the PDF's own outline, Night Mode (2026-11-13), two pages side by side (2026-11-14) and Reading View, the text reflowed to the screen (2026-11-23). Not built: reopening a document at the page last read (claimed 2026-11-24, never landed) and any book format other than PDF. Earlier: **Partial** (2026-10-27) — the **navigation** half for one explicitly named format: `PageRenderer.outline(for:)` reads a PDF's own table of contents and resolves it against the pages the document shows now, dropping any entry whose page was deleted and gathering both outlines when a document was built from two PDFs. Entries keep the author's order and nesting, so a reordered document's outline will not ascend — a true description of the file rather than a re-sort. Read-only: no schema change, nothing stored, no UI. **A UI arrived 2026-11-01/02:** the editor's More menu has **Contents**, listing the document's own entries with their nesting and jumping to a page on tap; an entry whose page has since gone opens nothing rather than leaving the editor blank. **Not driven in a running app** — the iOS UI tests cannot run on this machine, see TEST_MATRIX. **User-created bookmarks, reading mode and non-PDF book formats remain Planned**, and the condition stands that any format must be named explicitly | F3/F4 |
| 37 | iCloud sync | **Built, not run against iCloud (2026-11-13)** — schema v10 queues every change; the store merges three ways, with conflict copies and tombstones; a CKSyncEngine adapter moves records and original files; Settings has the sync screens. Tested against a pretend server with several devices, never against a real container, since none exists for this bundle ID. Needs an Apple team and container (`APPLE_SETUP.md`); off while `PaperNestICloudContainer` is empty. Bookmarks, templates, saved stamps, playback places and transcripts are not synced. Earlier: **Planned** — design in ARCHITECTURE.md; needs an Apple team and container | M2/F6 |
| 38 | Dropbox / Google Drive / other providers | **Planned** | F6 |
| 39 | Remote files without downloading first (cached / remote-only / downloading / offline states) | **Planned** | F6 |
| 40 | Wi-Fi transfer to a Mac or PC; cable/Files access | **Done (2026-11-26)** — native share; and on iPhone and iPad, PaperNest's folder in the Files app and in Finder over a cable: files put there arrive in the library's Inbox (a folder as a folder), and leave it once the library holds their exact bytes; Settings → Show in Files. **Wi-Fi transfer, 2026-11-26:** Import → Wi-Fi Transfer… shows an address and a one-time code; a computer's browser on the same network sends files to the Inbox and downloads the library's documents (as PDF) and files while the screen is open; on the Mac too since 2026-11-26. Not tried over a real network: this Mac's firewall holds such connections. See TEST_MATRIX "PaperNest's folder in the Files app", "Wi-Fi transfer" and "Wi-Fi transfer on the Mac" | F6 |
| 41 | Nearby / Email / cloud-upload share destinations | **Partial (checked 2026-11-29)** — the system share sheet (AirDrop, Mail, other apps); Save, through the system's file picker, which reaches iCloud Drive and other providers' folders; Save to Photos for pages and videos (2026-11-23/24); and Wi-Fi transfer (row 40). No Email or cloud-upload button of PaperNest's own. Earlier: **Partial** — native share sheet only | F2/F6 |
| 42 | Audio and video playback, audiobooks, playlists, speed, background, resume | **Done (2026-11-25)** — PaperNest's player plays audio and video file items: seek, ±15 s, speed, fit/fill, title, artist and cover, `.m4b` audiobooks, the place left (2026-11-24), background audio with Now Playing controls (2026-11-24), a folder or list played as a queue with previous/next, shuffle and repeat (2026-11-25), and picture in picture on iPhone and iPad (2026-11-25; tested on the iPad Simulator, since the iPhone Simulator has none). Not on the Mac: picture in picture. No MP3 file has been played in a test. Earlier: **Partial (2026-11-24)** — audio and video file items play in PaperNest's own player: seek, elapsed/remaining, ±15 s, speed, fit/fill, title/artist/cover from the file, `.m4b` audiobooks, playback after a relaunch (F7a; TEST_MATRIX "Audio and video play in the library"). Since then: remembered position (2026-11-24, schema v21), background audio while the player is open, and the system's Now Playing controls (lock screen, Control Center, the Mac). Playlists, previous/next, shuffle/repeat and picture-in-picture are not built. Earlier: **Planned; explicitly confirmed 2026-10-23** — includes seek, metadata/artwork, previous/next, shuffle/repeat, system controls and supported picture-in-picture. **Groundwork done 2026-10-28:** `MediaInspection.inspect(at:)` reads a file's own length, whether it has sound and picture, and its title and artist — from the file, never from its name. `.commonMetadata` turned out to be empty for a tagged WAV, so it filters `.metadata` by common identifier instead. **Extended the same day:** `albumName` and `artwork` are read too — artwork as the bytes the file carries rather than a re-render — and `hasVideo` is now measured on a real video track from a generated `.mov`, with the test proven able to fail. Three containers have been read (WAVE, M4A, QuickTime) from two generated fixtures; `AVAssetExportSession` was rejected for them because its export API is deprecated below the package's macOS floor. Before 2026-11-24 nothing played and nothing called it. MP3 is still untested (no MP3 encoder to make a fixture). | F7a/F7b |
| 43 | Convert media to MP3 / extract audio | **Partial (2026-11-24)** — a video's Info sheet has Extract Audio, and other audio has Convert to M4A: AAC through the system's encoder, with progress and Cancel, saved beside the original. MP3 output still needs a third-party encoder and an owner licensing decision. Earlier: **Planned; explicitly confirmed 2026-10-23** — progress, cancellation and real output verification. **Codec review done 2026-10-28, and it settles half the row:** this machine reports 16 audio encoders (`aac alac flac opus lpcm alaw ulaw ilbc ima4 …`) and **MP3 is not one of them**, while MP3 *decoding* is available; `AVAssetWriter` refuses `.mp3` as an output type outright. So **"convert to MP3" needs a third-party encoder in the app** — the licensing question, now a certainty — while **"extract audio" can be built today** to M4A/AAC or losslessly to ALAC/FLAC/WAV. **Which of the two to ship is an owner decision and is open**; nothing may be labelled MP3 until it is settled. No engine built. | F7c |
| 44 | Audio/video → editable transcript with timestamps and export | **Done (2026-11-25)** — the player's Transcript transcribes on the device (Apple's speech models; the audio is never sent) into timestamped lines: a time plays from there, a line can be corrected and is kept, the transcript shares as text, and search finds recordings by what was said. iOS 26 and macOS 26. The iOS Simulator has no speech models, so recognition is tested on the Mac. Earlier: **Planned; explicitly confirmed 2026-10-23** — disclose on-device vs network per engine; persist transcript edits | F7d |
| 45 | Smart Eraser / object removal in photos | **Planned** — preview, undo, original preserved | F8 |
| 46 | Built-in browser, downloads, save web content | **Partial (2026-11-25)** — iPhone and iPad: Import → Web Page… opens a page privately and saves it as a PDF document (print-system pages); since 2026-11-26 it also downloads the files a page offers, asking first, into the folder on show. On the Mac too since 2026-11-26. No tabs or history. See TEST_MATRIX "Save a web page as PDF" and "Downloads in the web page sheet" | F8 |
| 47 | VPN with real connection state and server choice | **Planned** — ship only with a working provider | F9 |
| 48 | Subscription, free trial, trial reminder, restore | **Partial — built, release blocked (2026-11-08; boundary 2026-11-13)** — StoreKit 2: monthly and yearly Pro with prices from StoreKit, a seven-day trial shown only when the App Store offers one, Restore and Manage, and the Free/Pro boundary the owner approved. Inert until real product IDs and legal links are set and App Store Connect is configured (`docs/PRO_SUBSCRIPTIONS.md`). No trial reminder is built, and no screen promises one. Earlier: **Planned** — StoreKit 2; prices from StoreKit | M5 |

---

## 4. Where PaperNest stands today (2026-11-29)

- **Done:** rows 1–7, 9–13, 15–21, 23, 24 (for an unedited document), 27, 28, 30, 31, 40, 42 and 44. Rows 11 and 28 are iPhone and iPad only.
- **Partial:** rows 8, 22, 25, 26, 29, 32, 35 (done for documents), 36, 37, 41, 43, 46 and 48, and rows 33 and 34 as the owner narrowed them.
- **Planned, not started:** rows 14 (RAR), 38 and 39 (cloud providers, remote files), 45 (Smart Eraser) and 47 (VPN).
- **Still unchecked:** what needs real hardware or services: a camera, Face ID, iCloud, App Store purchases and a real network. The evidence for each row is in [TEST_MATRIX.md](TEST_MATRIX.md), including work outside this list.
- Current branch, commits and uncommitted work are in [SESSION_HANDOFF.md](SESSION_HANDOFF.md). Each finished slice is committed (owner, 2026-10-28); nothing is pushed without the owner.

## 5. What is left, and what it waits on

The delivery order in FEATURE_EXPANSION.md was written before most of this landed; this is the list as of 2026-11-29.

1. **Waits on an owner decision** (section 6): RAR (row 14); editing a PDF's own content (25); an object-removal engine (45); a VPN provider (47); cloud providers (38, 39); an MP3 encoder (43); a WebP encoder, for export only (32); the trial reminder (48).
2. **Waits on Apple accounts:** iCloud (37) and Pro's release (48) need the Apple team, the container, the products and published legal links.
3. **Can be built now:**
   - pictures of file contents in the library grid (8);
   - reopening a document at the page last read (36); take the schema number from Current claims, since the 2026-11-24 claim on v21 never landed and v21 and v22 are used;
   - receiving files and app lock on the Mac (11, 28);
   - picture in picture on the Mac (42);
   - screens for the engine-only compression paths (35);
   - tabs and history in the web page sheet (46).

Each slice: meaningful store tests, persistence and relaunch, rollback on failure, real iOS interaction tests, Mac and iOS compiles, layout checks in en/fr/es on iPhone and iPad, and an honest TEST_MATRIX row.

## 6. Decisions the owner still has to make

1. **Trial reminder** — the Free/Pro boundary was approved on 2026-11-13, and prices and the trial come from App Store Connect. Still open: whether to build the Day-5 reminder (a local notification, an email, or neither). Until one exists, no screen may promise it. Ads were decided for the free version on 2026-11-13, then left for later.
2. **Apple Developer team, bundle ID and iCloud container** — blocks iCloud (row 37), Pro's release (48), and real-camera and device checks (`APPLE_SETUP.md`).
3. **RAR extraction** — which library, under which licence.
4. **Editing a PDF's own content (F5)** — Office conversion was dropped on 2026-10-28 and partly reopened as import on 2026-11-15. Edit Text and Edit Picture cover and replace (2026-11-24). Editing the content stream itself is still build or license.
5. **MP3 output** — a third-party encoder and its licence, or M4A only (row 43).
6. **Object removal (Smart Eraser)** — which engine: a bundled model and its licence, or a disclosed service. Transcription was built on the device only (2026-11-25); no network service was added. PaperNest will not ship an invented assistant or fabricated output.
7. **VPN (F9)** — provider, entitlement, provisioning, billing and privacy policy. Until then there is no VPN UI.
8. **Cloud providers** — which ones first, and the developer credentials for each.
9. **WebP export** — a WebP encoder (libwebp) and its size, or import only (row 32).

## 7. Non-negotiables carried into every slice

- `LibraryStore` (SQLite) stays the only metadata authority. Assets stay immutable and content-addressed. A mutating call commits before it returns.
- `PageGeometry` stays the only coordinate mapping. Originals are never modified; edits are `PageTransform`s with history.
- Swift 6 strict concurrency, warning-free builds, all strings through `L10n` in en/fr/es, iPhone/iPad/native Mac, keyboard access and VoiceOver.
- **No simulated functionality**: no fake sync indicators, no mock purchases, no fabricated OCR, no disabled marketing tiles, no "redaction" that only draws a black box.
- Record real command outcomes in TEST_MATRIX. Never mark an unrun check as passed.
- Check "Who is editing what" at the top of [SESSION_HANDOFF.md](SESSION_HANDOFF.md) before editing shared UI files.
