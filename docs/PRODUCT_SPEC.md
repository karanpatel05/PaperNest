# Product spec

The brief is `CLAUDE_CODE_PROMPT.md`. This file records how features behave and the product decisions made while building them. A status label marks anything not yet built.

## Positioning

PaperTack is a scanner and notebook for people who capture paper on iPhone, organize and annotate on iPad, and finish on Mac. The priorities are scan quality, reliable storage, responsive writing, simple navigation and honest behavior. Matching every feature of Adobe Scan, CamScanner or Goodnotes is not a launch goal. The branding and interface are original.

Launch markets are the United States and Canada. English, French and Spanish ship together on all three platforms.

## Library

- An item is a **document** (scans and imports) or a **notebook** (written pages; may mix in scans and PDF pages).
- Items have a name, an optional folder, a favorite flag and dates. Tags exist in the data model but have no UI yet.
- Names never collide within a folder. A second "Receipt" becomes "Receipt 2". The comparison ignores case and accents, so "Résumé" and "resume" count as the same name.
- Sidebar scopes are All Documents, Favorites and Recently Deleted. Folder UI is planned.
- **Recently Deleted:** deleting moves an item there. It stays recoverable for **30 days**, then is purged at the next launch after expiry. Delete Permanently asks for confirmation. Originals shared with another item are kept.
- **Search:** titles, matched by word prefix and ignoring accents ("releve" finds "Relevé"). OCR text and typed notes will be added to the same index in M4. Handwriting is not searchable and is never described as searchable.

## Import

- Supported types are PDF, JPEG and PNG. The type is detected from the file's bytes, not its extension.
- PDFs stay vector PDFs. Pages are never rasterized on import, so text stays selectable.
- **Password-protected PDFs:** the user is asked for the password, and a wrong password can be retried. After unlocking, the library keeps an unlocked copy and the password is never stored. The prompt tells the user this.
- **PDFs with author restrictions** (copying or printing disabled, under an owner password nobody is given) are imported and **keep their limits** — changed 2026-11-13 at the owner's decision, after every USCIS form turned out to be one. Such a file can be read, searched, marked up, filled in and, where its author allows, printed. Where copying is off its text cannot be copied out and it can be exported only as a PDF that is just as closed; where printing is off it is not printed. One case is still declined: a file that needs a password to open *and* is restricted, because the unlocked copy the library keeps could not carry the limits.
- Damaged, truncated, empty, unreadable and unsupported files are rejected with a per-file reason. In a batch import the other files still import.
- Duplicate content is stored once, but each import creates its own item.
- Images are stored upright by applying their EXIF orientation. When an image carries no trustworthy resolution (phone cameras write 72 dpi), its page is sized so the long edge is 11 in.
- Mac: File > Import (⌘O), drag and drop onto the library, and Edit > Paste (files, PDF, PNG and TIFF; TIFF is converted to PNG). Continuity Camera import is planned.
- iPhone/iPad: the VisionKit document camera handles automatic and manual capture, edge detection, perspective correction and multi-page sessions. Unsupported devices see a disabled Scan button and can still import. *Status: implemented, not compiled.*

## Page editing (non-destructive)

- Rotate left or right, Grayscale, Black & White (automatic global threshold), brightness, contrast, and Revert to Original.
- Reorder by dragging thumbnails or with ⌥⌘↑/↓. Delete pages. Add pages from files after the selected page.
- Every edit can be undone and redone, and is saved before it appears in the UI. The original file is never changed, and the history of previous transforms is kept.
- Deleted pages can be restored with Undo until the app quits. They are removed permanently at the next launch.
- **Crop:** a rectangle drawn over the page as it is shown (rotated, uncropped), with corner and edge handles, drag-to-move, a thirds guide and Reset. It's stored relative to the original, so it stays right if the page is rotated later, and export matches the editor. Crops smaller than 5% of a side aren't possible. Mac: Page > Crop… (⌘K) and the toolbar; iPhone: the bottom toolbar. Undoable like every edit. VoiceOver reads the crop as "70% wide by 75% tall" and offers Reset. Resizing with VoiceOver isn't supported yet.
- **Rescan / replace a page:** "Rescan Page" (iPhone/iPad camera) or "Replace Page with File…" (all platforms; Mac: Page menu). The page keeps its place and identity. If the new capture has several pages, the first replaces the page and the rest are inserted right after it. The chosen look (filter, brightness, contrast) carries over; crop and rotation reset because they described the old capture. Undo/redo restore the previous scan until the app quits; replaced scans are removed at the next launch. Password-protected PDFs prompt as usual.
- **Scan Pages** (iPhone/iPad) adds camera pages after the selected page. Without a document camera (e.g. the Simulator), the camera items are disabled.

## Export

Export never changes the library. Users choose the format, the pages (all, current or a range) and the format's options, then save with the system save panel or share.

- **PDF:** pages appear in the order shown. Imported PDF pages keep their vector content and selectable text. Pages with a filter are exported as images. Paper size can be Original, US Letter or A4. Content is always scaled to fit and **never cropped**, and the paper turns to match landscape pages. Image quality is Best (lossless), Balanced (JPEG, up to 300 dpi) or Smaller File (JPEG, up to 150 dpi). The final file size is shown after export. No target file size is promised.
- **JPEG/PNG:** one image per page at 72, 150, 200 or 300 dpi, with adjustable JPEG quality. Pages are rendered onto white, so dark ink on transparent originals survives JPEG export. Multiple pages go into a ZIP or separate files, named `Name-001.jpg` and so on in page order.
- Characters that are unsafe in filenames are replaced. Empty names fall back to "Document".
- Planned: TXT (M4), basic DOCX in an editable-text variant and a page-images variant (M4), and searchable PDF (M4).
- Links and annotations in an imported PDF survive export when the page is unedited, at original paper size, with no ink and no searchable-text layer — the page is copied rather than redrawn. Edit it, pick Letter or A4, add ink or ask for a text layer, and the page is redrawn: what its annotations show on paper (a form's answers, boxes and stamps marked for printing) is drawn into the page, while links stop working and a field can no longer be changed there. Compressing it re-encodes a text-free page the same way. A JPEG, PNG or HEIC picture of a page shows the same annotation marks a PDF export of it would.
- What a PDF keeps in annotations is shown on the page as other readers show it: a form's typed answers and ticks, boxes and stamps another app drew. Links are tappable rather than drawn; anything its author hid stays hidden. A form field's widget and name survive on an unedited page; no document-level form dictionary is written, so filling it in another reader is not verified.
- Compression can shrink a scanned PDF: a page with no text of its own is re-encoded at the preset, and kept only when that really is smaller than the page already is. A 1600×2000 scan went from 193,043 bytes to 113,235 at Strong and 56,430 at Smallest. The same applies to a PDF kept as a loose file (2026-10-27): 193,043 → 111,920 at Strong, 55,115 at Smallest. Light is 300 dpi and upsamples most scans, so it leaves the page as it is. Known limitation: a page with text is never rasterized — it would destroy the words — and most scanner apps embed an invisible OCR layer, which counts as text, so only image-only scans compress.

- A PDF export can be given a password that is required to open it (2026-10-27). It is encrypted with **AES-128** — the standard security handler, revision 4 — which is what Apple's APIs produce. The cipher is sound; the key derivation is fast, so the protection is only as good as the password. It is not AES-256. Say that plainly wherever it is offered: never "secure" or "military-grade". The password is not stored anywhere.
- Known limitations: a password-protected PDF cannot be compressed; permissions (allow printing, allow copying) cannot be set, only whether a password is needed to open; the password must be **ASCII**, so an accented one is refused — measured, as even a Latin-1 password failed to write; and only its first 32 bytes are honoured.

- A signature can be drawn once, kept and placed on any page (2026-10-27, engine only). **It is a picture of a handwritten signature and nothing more.** PaperTack does not sign documents: there is no certificate, no timestamp and no tamper-evidence, the placed ink proves nothing about who put it there, and anyone with the file can copy it onto another. Never describe a document as "signed", "verified" or "secure" because a signature was placed on it.

## Settings

iPhone and iPad open Settings from the library's ⋯ menu; the Mac uses the standard Settings window (⌘,). There is **no login or user profile**. Identity comes from the user's Apple account: iCloud for sync (M2) and the App Store for purchases (M5). The brief rules out a separate account system.

- **Storage:** live documents and pages, space used on this device, and the Recently Deleted retention period.
- **Export All Documents…:** a ZIP with every document (not Recently Deleted) as a PDF, as shown with edits applied, to save or share as a backup. Empty documents are skipped. Shows progress and can be cancelled.
- **Language:** the current app language. iPhone/iPad: "Change Language…" opens the app's page in iOS Settings (per-app language). Mac: a note pointing to System Settings > General > Language & Region > Applications.
- **About:** version and build, and the statement that documents are processed on the device and their contents are never used for ads or tracking. (It said "no ads and no tracking" until the free version got ads on 2026-11-29.) Update it when sync ships.
- Not shown until real: iCloud sync status (M2), Pro plan / Restore Purchases / Manage Subscription (M5), and support/privacy/terms links (release-blocked until the pages exist).

## Free and Pro (to be built in M5)

Pro is one subscription covering iPhone, iPad and Mac (universal purchase). Prices are configured in App Store Connect and never hard-coded. The paywall displays prices supplied by StoreKit.

| Free | Pro |
|---|---|
| Unlimited local scans and imports | Everything in Free |
| Crop, rotate, basic filters | Batch OCR and searchable PDF |
| PDF/JPEG/PNG export, no watermark | TXT and basic DOCX export |
| All three interface languages | Advanced PDF tools |
| 3 notebooks (a configurable product assumption) | Unlimited notebooks |
| | Additional annotation tools |
| | iCloud sync |

Launch prices, set by the owner on 2026-12-02: **US $0.99 per month or $7.99 per year.** These replace the brief's proposals ($3.99 and $24.99). **Not decided yet (owner):** the Canadian prices (the brief's CA$5.49 and CA$34.99 went with the old US prices), and whether any introductory offer stays. The brief's optional first annual term at US$19.99 / CA$26.99 now costs more than the $7.99 regular year, so it can't stand as written. The app advertises a free week only when App Store Connect has a free one-week introductory offer (`docs/PRO_SUBSCRIPTIONS.md`), and in each country or region a subscription can carry only one introductory offer at a time. The app shows only the prices and offers StoreKit actually returns for the customer, and it never works out a discount or a "per month" figure from them. There is no lifetime or weekly plan.

When Pro expires, documents stay viewable and ordinary export keeps working. New premium operations stop, and nothing is deleted or locked away. A route to download existing iCloud documents remains available.

Restore Purchases and Manage Subscription are always reachable. The paywall shows the renewal price, term and offer conditions, plus links to support, privacy and terms pages. Release is blocked until those pages exist.

## Sync (to be built in M2)

Sync is optional, uses the user's private iCloud database, and needs no separate account. It is eventual, never instantaneous. Edits work offline. Unmergeable concurrent edits produce a conflict copy instead of silently overwriting. It uses the user's own iCloud storage, never "unlimited" storage. Sync is not a backup, and export remains the backup path.

## Privacy

Documents are processed on the device. Their contents are never sent to an ad network, used for ads or tracked. There is no analytics SDK. Document content, images, handwriting and account identifiers are never logged.

**Ads (owner, 2026-11-13; built 2026-11-29).** The free version on iPhone and iPad shows Google ads, and Pro shows none. The ads are a banner under Home and the library lists, plus a full-screen ad after a finished export, at most once every five minutes. They are personalised only if the person allows tracking in Apple's prompt, which comes after Google's consent form where the law requires one (EU, UK, Switzerland). The Mac has no ad network, because Google's ad SDK does not run there. A free user on the Mac sees a PaperTack Pro card in the same place instead. Nobody sees ads while Pro cannot be bought. This supersedes the brief's "No advertising SDK or behavioral tracking in the first implementation" (`CLAUDE_CODE_PROMPT.md`, left unchanged). Details: `docs/PRO_SUBSCRIPTIONS.md`. Tests and screenshots use synthetic documents. Encryption beyond the platform's file protection is not claimed.

## Reviews and feedback

The app gives nothing in exchange for ratings, and review prompts are never gated on sentiment. A private feedback channel is planned, separate from App Store reviews.
