# PaperNest Feature Roadmap

## Purpose

This brief identifies high-value features PaperNest can add when compared with Adobe Acrobat, Goodnotes, and CamScanner. It is intended for Claude Code to use as an implementation input. It does not replace `CLAUDE_CODE_PROMPT.md`, `docs/IMPLEMENTATION_PLAN.md`, `docs/ARCHITECTURE.md`, or the current session handoff.

For the current implementation truth, read [`docs/CLAUDE_CODE_STATUS.md`](CLAUDE_CODE_STATUS.md) and the Current claims section of `docs/SESSION_HANDOFF.md` before selecting a slice.

PaperNest should not pursue feature-count parity. Its product advantage is a native, local-first, privacy-conscious document workspace that preserves editable originals across scanning, notebooks, PDF editing, and export.

## Current comparison snapshot

- Adobe Acrobat is strongest in PDF editing, file comparison, forms, signatures, redaction, password protection, sharing/review, and document AI.
- Goodnotes is strongest in handwriting, notebooks, templates, handwriting search/conversion, audio notes, collaboration, and study-oriented AI.
- CamScanner is strongest in fast capture, book/ID scanning, scan cleanup, OCR, cloud/web access, conversion, signatures, watermarks, and document sharing.

Reference pages:

- [Adobe Acrobat features](https://www.adobe.com/acrobat/features.html)
- [Goodnotes plans and features](https://support.goodnotes.com/hc/en-us/articles/13808767840015-Compare-Goodnotes-Plans-and-Features)
- [CamScanner features](https://www.camscanner.com/)

## Recommended priorities

## Current implementation status

Already substantially implemented: OCR correction/search snippets, DOCX layouts and export preview, PDF comparison, templates/stationery, structured capture, text/image stamps, duplicate cleanup, and redaction warning flows.

Still incomplete or requiring verification: the PaperNest branded watermark preset, scanner feedback/book mode, forms/signatures/security output behavior, device camera capture, Mac/VoiceOver/Dynamic Type/dark-mode/localization coverage, real iCloud sync, subscriptions, and release hardening.

Do not restart an implemented feature. Select the next unblocked slice from `docs/CLAUDE_CODE_STATUS.md`, and verify the current tree before editing.

### P0 — close core workflow gaps

These should be considered before adding broad AI or collaboration features.

1. **OCR workflow completion**
   - Automatic OCR after scanning, with a real pending/completed/failed state.
   - Per-document language selection and automatic language detection where supported.
   - OCR correction/editor view with page-level previews.
   - TXT export with page separators and a warning for empty/unrecognized content.
   - Search snippets that show the matching page and recognized text context.
   - Keep OCR local by default.

2. **PDF forms**
   - Detect and display existing PDF fields where possible.
   - Fill text fields, checkboxes, radio buttons, dates, and dropdowns.
   - Preserve fillability when exporting an otherwise unchanged PDF.
   - Clearly explain when an edited page must be flattened.

3. **Sign and request signatures**
   - Create, save, place, resize, and remove signatures and initials.
   - Add date, name, and text fields.
   - Export a flattened signed copy without modifying the editable original.
   - Defer sending/signature workflow until there is an approved sharing backend.

4. **Document security**
   - Password-protected PDF export.
   - Optional restrictions for editing, copying, and printing where technically reliable.
   - Manual redaction tool with a review-before-apply step.
   - Flatten redactions so hidden text cannot remain recoverable in the output.
   - Secure deletion and a clear statement of what is and is not encrypted.

5. **PDF comparison**
   - Select two PDFs or two revisions of one document.
   - Provide side-by-side and overlay views.
   - Highlight changed, added, and removed text where OCR/text data permits.
   - Show page additions, deletions, and reorderings.
   - Never claim semantic comparison when only image-level comparison is available.

6. **Capture quality feedback**
   - Live feedback labels: Move closer, Hold steady, Improve lighting, and Ready.
   - Detect blur, glare, clipped edges, excessive skew, low contrast, and duplicate pages.
   - Book mode with page-curvature correction.
   - Optional blank-page detection.
   - Keep ID/card and whiteboard modes honest and functional.

### P1 — high-value productivity features

7. **Export expansion**
   - Finish the two DOCX modes already described in the product brief: editable text and appearance-preserving page images.
   - Add structured table/receipt export to XLSX only after a real table-detection path exists.
   - Add export previews, progress, cancellation, output-size estimates, and clear limitations.

8. **Templates and stationery**
   - Reusable blank, lined, grid, Cornell, planner, meeting, checklist, and form templates.
   - User-created templates without a marketplace dependency.
   - Keep template rendering compatible with existing editable page models.

9. **Review links and comments**
   - Read-only and comment-only links.
   - Per-page comments, replies, resolution state, and author identity.
   - Version history and conflict copies for concurrent edits.
   - Do not build real-time collaboration until sync and conflict behavior are production-ready.

10. **Structured capture**
    - Receipt fields: merchant, date, total, tax, currency.
    - Business-card fields: name, company, phone, email, address.
    - Invoice fields: supplier, invoice number, due date, line items, total.
    - Always show extracted values for review before saving.

11. **Watermarks and reusable stamps**
    - Confidential, Draft, Approved, Paid, and custom text/image stamps.
    - Reusable stamp presets with localized labels.
    - Distinguish editable stamps from flattened export marks.

12. **Duplicate and cleanup assistant**
    - Detect exact and near-duplicate pages/documents.
    - Suggest blank-page removal and repeated-page cleanup.
    - Never delete automatically; require explicit confirmation and preserve undo.

### P2 — differentiation and premium expansion

13. **Handwriting-to-text**
    - Convert a selected PencilKit region only after genuine recognition is implemented and tested.
    - Show a correction preview before replacing or inserting text.
    - Preserve the original ink and allow undo.

14. **Handwriting search**
    - Search handwritten notes only after validated recognition exists.
    - Show confidence and source-page context.
    - Do not label ink as searchable merely because it is stored as strokes.

15. **Presentation mode**
    - Full-screen notebook/PDF presentation.
    - Page navigation, laser pointer, and optional presenter controls.

16. **Audio-linked notes**
    - Record audio associated with a page or note region.
    - Provide pause/resume, playback, deletion, and export behavior.
    - Consider only after storage, sync, privacy, and background recording design is approved.

17. **Local document assistant**
    - Summarize selected documents, extract action items, and answer questions over selected pages.
    - Prefer on-device processing where feasible.
    - Cloud processing requires explicit consent, entitlement checks, privacy documentation, and a clear data-retention policy.

## Explicit non-goals for the next slices

Do not add decorative or disabled navigation tiles for unfinished features. Do not implement AI chat, flashcards, infinite whiteboards, real-time co-editing, synchronized audio/ink, advanced handwriting conversion, transcription, or a template marketplace until the underlying architecture and privacy decisions are approved. These are already called out as deferred in `CLAUDE_CODE_PROMPT.md`.

## Recommended implementation order

1. Finish current OCR status, correction, language override, TXT export, and DOCX export work.
2. Add scan-quality feedback and book-mode capture.
3. Add PDF forms, signatures, password export, and manual redaction.
4. Add PDF comparison.
5. Add templates, structured capture, reusable stamps, and duplicate cleanup.
6. Add review links/comments only after real sync and conflict handling are verified.
7. Evaluate handwriting conversion, presentation mode, audio, and local document assistance as separate projects.

## Cross-cutting acceptance rules

- Follow `AGENTS.md`, `CLAUDE_CODE_PROMPT.md`, `docs/ARCHITECTURE.md`, `docs/CLEAN_NATIVE_DESIGN.md`, and `docs/SESSION_HANDOFF.md`.
- Inspect the current implementation before editing. Do not duplicate an existing feature or create a second source of truth.
- Use `LibraryStore` as the metadata authority and keep assets content-addressed.
- Preserve originals; edits must remain reversible where the existing model supports history.
- Use `PageGeometry` for all coordinate conversion.
- Localize all user-visible strings in English, French, and Spanish through `L10n`.
- Add accessibility identifiers and values for interactive UI.
- Add unit tests for core logic and iOS UI tests for user-visible flows.
- Build for macOS and iOS Simulator as applicable.
- Record actual command outcomes in `docs/TEST_MATRIX.md`.
- Do not claim device, iCloud, signing, subscription, or external-editor verification unless it was actually performed.
- Do not add fake sync, fake OCR, fake purchases, or placeholder controls that do nothing.

## Claude Code execution prompt

Copy the prompt below into Claude Code when starting implementation:

```text
You are implementing the next PaperNest feature slice in the shared repository.

Read these files first:

1. AGENTS.md instructions supplied by the repository owner
2. docs/SESSION_HANDOFF.md — read Current claims and Who is editing what
3. docs/IMPLEMENTATION_PLAN.md
4. CLAUDE_CODE_PROMPT.md
5. docs/ARCHITECTURE.md
6. docs/CLEAN_NATIVE_DESIGN.md
7. docs/FEATURE_ROADMAP_CLAUDE_CODE.md
8. docs/CLAUDE_CODE_STATUS.md

Choose the next unblocked feature according to the roadmap order. Prefer finishing an existing partially implemented capability before starting a new product area. If the current handoff or owner direction specifies a different slice, follow that direction.

Before editing:

- Inspect the relevant source, tests, project.yml, and current git state.
- Confirm which files are claimed by the other agent.
- State the exact feature slice, goals, non-goals, files likely to change, and verification plan.
- Do not modify CLAUDE_CODE_PROMPT.md.
- Do not create fake UI, fake OCR, fake sync, fake purchases, or disabled marketing controls.

Implementation requirements:

- Swift 6 strict concurrency and warning-free builds.
- LibraryStore remains the only metadata authority.
- Assets are written durably before metadata references them.
- Preserve originals and use PageGeometry for coordinates.
- Localize every user-visible string through L10n in en/fr/es.
- Add accessibility identifiers and accessibility values for interactive views.
- Keep iOS-only code behind #if os(iOS).
- Use synthetic fixtures for tests, never real documents.
- Follow the existing native PaperNest design language and check compact iPhone layouts, iPad layouts, Dynamic Type, dark mode, French, and Spanish.

Testing requirements:

- Write or update unit tests for all new core behavior.
- Add iOS UI tests for the main user-visible flow.
- Run the smallest relevant tests first, then ./scripts/test.sh and the relevant build commands.
- Use ./scripts/swift.sh for Swift commands.
- Record real pass/fail/blocked outcomes in docs/TEST_MATRIX.md.
- Do not call a check passed if it was not run.

At the end, report:

1. What was implemented.
2. What files changed.
3. Tests/builds actually run and their results.
4. Any limitations or unverified checks.
5. The next recommended slice from the roadmap.
```

